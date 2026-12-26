// Native macOS unsaved-changes guard for document close and app quit.
// Wraps SwiftUI's DocumentGroup window delegate safely using message forwarding so normal
// document operations (Save, Save As, Duplicate, Revert) keep working untouched while guaranteeing
// a Save / Cancel / Don't Save prompt whenever the user closes or quits with unsaved changes.

import AppKit
import Foundation

extension Notification.Name {
    static let landscapeLogicsDidSaveDocument = Notification.Name("app.landscapelogics.native.didSaveDocument")
}

@MainActor
final class LandscapeLogicsAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        StudioAppearanceStore.shared.applySystemAppearance()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        StudioAppearanceStore.shared.applySystemAppearance()
        Task { await AccountSync.shared.refreshAfterApplicationActivation() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let dirty = EditorRegistry.shared.all.filter { $0.hasUnsavedChanges() }
        guard !dirty.isEmpty else { return .terminateNow }

        let names = dirty.map { $0.project().name }
        let alert = NSAlert()
        alert.alertStyle = .warning
        if dirty.count == 1, let name = names.first {
            alert.messageText = "Do you want to save the changes made to “\(name)” before quitting?"
        } else {
            alert.messageText = "You have \(dirty.count) Landscape Logics projects with unsaved changes."
        }
        alert.informativeText = "Your changes will be lost if you quit without saving."
        alert.addButton(withTitle: "Save & Quit")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Changes")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            // Saving finishes after this returns (and an untitled project asks where to save), so quit only once every
            // save is done. A cancelled or failed save keeps the app open with that window in front.
            saveInTurn(dirty) { allSaved in sender.reply(toApplicationShouldTerminate: allSaved) }
            return .terminateLater
        case .alertThirdButtonReturn:
            for handle in dirty {
                handle.clearUnsavedChanges()
                handle.window?.isDocumentEdited = false
            }
            return .terminateNow
        default:
            return .terminateCancel
        }
    }

    /// Saves each project one after another, then calls `done` with whether every save went through.
    private func saveInTurn(_ handles: [EditorHandle], done: @escaping (Bool) -> Void) {
        guard let handle = handles.first else { return done(true) }
        let rest = Array(handles.dropFirst())
        handle.window?.makeKeyAndOrderFront(nil)
        guard let doc = handle.window?.windowController?.document as? NSDocument else {
            NSApp.sendAction(#selector(NSDocument.save(_:)), to: nil, from: nil)
            handle.clearUnsavedChanges()
            return saveInTurn(rest, done: done)
        }
        DocumentSaveRequest.save(doc) { [weak self] saved in
            guard saved else { return done(false) }
            handle.clearUnsavedChanges()
            guard let self else { return done(true) }
            self.saveInTurn(rest, done: done)
        }
    }
}

/// Runs NSDocument's own save (the save panel for an untitled project) and reports when it has finished.
/// `NSDocument.save(_:)` returns before the file is written, so checking right after it can't tell whether it worked.
@MainActor
final class DocumentSaveRequest: NSObject {
    private static var pending: [ObjectIdentifier: DocumentSaveRequest] = [:]
    private let done: (Bool) -> Void

    private init(done: @escaping (Bool) -> Void) {
        self.done = done
    }

    static func save(_ doc: NSDocument, then done: @escaping (Bool) -> Void) {
        let request = DocumentSaveRequest(done: done)
        pending[ObjectIdentifier(request)] = request
        doc.save(withDelegate: request, didSave: #selector(DocumentSaveRequest.document(_:didSave:contextInfo:)), contextInfo: nil)
    }

    @objc func document(_ document: NSDocument, didSave: Bool, contextInfo: UnsafeMutableRawPointer?) {
        Self.pending.removeValue(forKey: ObjectIdentifier(self))
        done(didSave)
    }
}

/// Forwarding NSWindowDelegate that intercepts `windowShouldClose` to prompt on unsaved changes.
@MainActor
final class WindowCloseProxy: NSObject, NSWindowDelegate {
    private weak var originalDelegate: NSWindowDelegate?
    private weak var handle: EditorHandle?

    init(wrapping original: NSWindowDelegate?, handle: EditorHandle) {
        self.originalDelegate = original
        self.handle = handle
        super.init()
    }

    override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) { return true }
        return originalDelegate?.responds(to: aSelector) ?? false
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let orig = originalDelegate, orig.responds(to: aSelector) { return orig }
        return super.forwardingTarget(for: aSelector)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let handle, handle.hasUnsavedChanges() else {
            return originalDelegate?.windowShouldClose?(sender) ?? true
        }
        let name = handle.project().name
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Do you want to save the changes made to “\(name)”?"
        alert.informativeText = "Your changes will be lost if you don’t save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don’t Save")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            guard let doc = sender.windowController?.document as? NSDocument else {
                NSApp.sendAction(#selector(NSDocument.save(_:)), to: nil, from: nil)
                return false
            }
            // The save finishes after this returns (an untitled project first asks where to save), so the window
            // stays open for now and closes once the save has gone through. A cancelled or failed save keeps it open.
            DocumentSaveRequest.save(doc) { [weak sender, weak handle] saved in
                guard saved, let sender else { return }
                handle?.clearUnsavedChanges()
                sender.isDocumentEdited = false
                sender.performClose(nil)
            }
            return false
        case .alertThirdButtonReturn:
            handle.clearUnsavedChanges()
            sender.isDocumentEdited = false
            return true
        default:
            return false
        }
    }
}

@MainActor
enum WindowCloseGuard {
    private static var proxies: [ObjectIdentifier: WindowCloseProxy] = [:]

    static func install(on window: NSWindow, handle: EditorHandle) {
        let key = ObjectIdentifier(window)
        if let existing = proxies[key], window.delegate === existing { return }
        let proxy = WindowCloseProxy(wrapping: window.delegate, handle: handle)
        proxies[key] = proxy
        window.delegate = proxy
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { _ = proxies.removeValue(forKey: key) }
        }
    }
}

/// Account windows that show CRM or Field data but do not have document-close semantics.
@MainActor
enum AccountViewWindowRegistry {
    private static let windows = NSHashTable<NSWindow>.weakObjects()

    static func register(_ window: NSWindow) {
        windows.add(window)
    }

    /// These windows can be dismissed without prompting; their stores are cleared in the same transition.
    static func closeForIdentityTransition() {
        let open = windows.allObjects
        for window in open {
            window.performClose(nil)
            if window.isVisible { window.orderOut(nil) }
        }
    }
}
