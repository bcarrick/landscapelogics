// Runs the web app's own project conversion code on the Mac, through JavaScriptCore, so the three apps share one
// implementation: Resources/web-interop.js is generated from the web app (npm run interop:native there) and defines
// LandscapeLogicsInterop.toSharedFile, .fromSharedFile and .metaFromProject.
//
// The cloud stores projects in the web app's own shape; this converts them to the shared .landscapelogics shape this app
// reads (and back), and builds the summary each cloud record carries.

import Foundation
import JavaScriptCore

public final class WebInterop: @unchecked Sendable {
    public static let shared = WebInterop()

    public enum InteropError: LocalizedError, Equatable {
        case missingScript
        case script(String)
        public var errorDescription: String? {
            switch self {
            case .missingScript: "The web app’s conversion code (web-interop.js) is missing from Landscape Logics."
            case .script(let message): "Couldn’t convert the project: \(message)"
            }
        }
    }

    private let queue = DispatchQueue(label: "app.landscapelogics.native.web-interop")
    // Touched only on `queue`.
    private var context: JSContext?
    private var functions: [String: JSValue] = [:]

    public init() {}

    /// A project in the web app's shape (as stored in the cloud) as a shared .landscapelogics file.
    public func sharedFile(fromWebProject json: Data) throws -> Data {
        try call("toSharedFile", json)
    }

    /// A shared .landscapelogics file in the web app's shape, for the cloud.
    public func webProject(fromSharedFile data: Data) throws -> Data {
        try call("fromSharedFile", data)
    }

    /// The summary a cloud record carries (ProjectMeta), for a project in the web app's shape.
    /// The web app's estimate lines for a project in its shape (its computeEstimate), as JSON objects
    /// {key, label, qty, unit, unitPrice, total, category}. Used to check the Mac's estimate against it.
    public func estimateLines(ofWebProject json: Data) throws -> [[String: Any]] {
        let data = try call("estimateLines", json)
        return (try JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
    }

    /// The copy of a design a homeowner link carries (the web app's trimProjectForShare), as JSON in its shape.
    public func shareDesign(ofWebProject json: Data) throws -> Data {
        try call("trimProjectForShare", json)
    }

    public func meta(ofWebProject json: Data) throws -> [String: Any] {
        let data = try call("metaFromProject", json)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw InteropError.script("bad summary") }
        return object
    }

    private func call(_ name: String, _ input: Data) throws -> Data {
        try queue.sync {
            let fn = try function(name)
            let context = fn.context!
            context.exception = nil
            let result = fn.call(withArguments: [String(decoding: input, as: UTF8.self)])
            if let exception = context.exception {
                context.exception = nil
                throw InteropError.script(exception.toString() ?? "unknown error")
            }
            guard let text = result?.toString(), result?.isString == true else { throw InteropError.script("no result") }
            return Data(text.utf8)
        }
    }

    /// A wrapper that parses its JSON argument, calls LandscapeLogicsInterop[name], and returns the result as JSON.
    private func function(_ name: String) throws -> JSValue {
        if let fn = functions[name] { return fn }
        let context = try loadedContext()
        guard let fn = context.evaluateScript("(function (text) { return JSON.stringify(LandscapeLogicsInterop.\(name)(JSON.parse(text))); })"),
              context.exception == nil else {
            throw InteropError.script(context.exception?.toString() ?? "can’t call \(name)")
        }
        functions[name] = fn
        return fn
    }

    /// Calls LandscapeLogicsInterop[name] with several JSON-able arguments and returns its result (plain JSON values:
    /// String, NSNumber, Bool, arrays, dictionaries, NSNull; nil for undefined). Used for the AI designer's rules.
    public func invoke(_ name: String, _ args: [Any] = []) throws -> Any? {
        let argsText = String(decoding: try JSONSerialization.data(withJSONObject: args.map { $0 is NSNull ? NSNull() : $0 }, options: [.fragmentsAllowed]), as: UTF8.self)
        return try queue.sync {
            let context = try loadedContext()
            guard let fn = context.evaluateScript("(function (name, args) { var r = LandscapeLogicsInterop[name].apply(null, JSON.parse(args)); return r === undefined ? undefined : JSON.stringify(r); })") else {
                throw InteropError.script("can’t call \(name)")
            }
            context.exception = nil
            let result = fn.call(withArguments: [name, argsText])
            if let exception = context.exception {
                context.exception = nil
                throw InteropError.script(exception.toString() ?? "unknown error")
            }
            guard let result, !result.isUndefined, let text = result.toString() else { return nil }
            return try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
        }
    }

    /// LandscapeLogicsInterop[name] when it's a value, not a function (a model name, a schema).
    public func constant(_ name: String) throws -> Any? {
        guard let text = try evaluate("JSON.stringify(LandscapeLogicsInterop.\(name))") else { return nil }
        return try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
    }

    /// Runs a script in the conversion context and returns its result as text (for tests).
    func evaluate(_ js: String) throws -> String? {
        try queue.sync {
            let context = try loadedContext()
            let value = context.evaluateScript(js)
            if let exception = context.exception {
                context.exception = nil
                throw InteropError.script(exception.toString() ?? "unknown error")
            }
            return value?.toString()
        }
    }

    /// Browser functions the web app's code uses that JavaScriptCore doesn't have on its own: base64 `atob`/`btoa`
    /// (terrain heights are stored base64-encoded, so without them every estimate on captured terrain came out 0).
    static let browserGlobals = #"""
    (function (g) {
      var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
      var lookup = {};
      for (var i = 0; i < chars.length; i++) lookup[chars.charAt(i)] = i;
      if (typeof g.atob !== 'function') g.atob = function (input) {
        var s = String(input).replace(/\s+/g, '').replace(/=+$/, '');
        var out = '', bits = 0, value = 0;
        for (var i = 0; i < s.length; i++) {
          var v = lookup[s.charAt(i)];
          if (v === undefined) throw new Error('atob: invalid character');
          value = (value << 6) | v; bits += 6;
          if (bits >= 8) { bits -= 8; out += String.fromCharCode((value >> bits) & 255); }
        }
        return out;
      };
      if (typeof g.btoa !== 'function') g.btoa = function (input) {
        var s = String(input), out = '';
        for (var i = 0; i < s.length; i += 3) {
          var a = s.charCodeAt(i), b = s.charCodeAt(i + 1), c = s.charCodeAt(i + 2);
          if (a > 255 || b > 255 || c > 255) throw new Error('btoa: character out of range');
          var n = (a << 16) | ((b || 0) << 8) | (c || 0);
          out += chars.charAt((n >> 18) & 63) + chars.charAt((n >> 12) & 63)
            + (i + 1 < s.length ? chars.charAt((n >> 6) & 63) : '=') + (i + 2 < s.length ? chars.charAt(n & 63) : '=');
        }
        return out;
      };
    })(this);
    """#

    private func loadedContext() throws -> JSContext {
        if let context { return context }
        guard let url = Bundle.main.url(forResource: "web-interop", withExtension: "js")
            ?? Bundle.module.url(forResource: "Resources/web-interop", withExtension: "js"),
            let script = try? String(contentsOf: url, encoding: .utf8) else { throw InteropError.missingScript }
        guard let context = JSContext() else { throw InteropError.script("JavaScriptCore isn’t available") }
        context.evaluateScript(Self.browserGlobals)
        context.evaluateScript(script, withSourceURL: url)
        if let exception = context.exception {
            throw InteropError.script(exception.toString() ?? "the script failed to load")
        }
        guard context.objectForKeyedSubscript("LandscapeLogicsInterop")?.isObject == true else { throw InteropError.script("LandscapeLogicsInterop isn’t defined") }
        self.context = context
        return context
    }
}
