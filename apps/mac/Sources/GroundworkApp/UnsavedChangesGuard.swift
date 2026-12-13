// Native macOS unsaved-changes guard for document close and app quit.
// Wraps SwiftUI's DocumentGroup window delegate safely using message forwarding so normal
// document operations (Save, Save As, Duplicate, Revert) keep working untouched while guaranteeing
// a Save / Cancel / Don't Save prompt whenever the user closes or quits with unsaved changes.

import AppKit
import Foundation

extension Notification.Name {
    static let groundworkDidSaveDocument = Notification.Name("app.groundwork.native.didSaveDocument")
}

@MainActor
final class GroundworkAppDelegate: NSObject, NSApplicationDelegate {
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
            for handle in dirty {
                handle.window?.makeKeyAndOrderFront(nil)
                if let doc = handle.window?.windowController?.document as? NSDocument {
                    doc.save(nil)
                } else {
                    NSApp.sendAction(#selector(NSDocument.save(_:)), to: nil, from: nil)
                }
                handle.clearUnsavedChanges()
            }
            return .terminateNow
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
            if let doc = sender.windowController?.document as? NSDocument {
                doc.save(nil)
            } else {
                NSApp.sendAction(#selector(NSDocument.save(_:)), to: nil, from: nil)
            }
            // If save succeeded (for an already-saved file) clear dirty and close;
            // for an untitled file where the save panel was cancelled, keep window open.
            if !handle.hasUnsavedChanges() {
                sender.isDocumentEdited = false
                return true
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
