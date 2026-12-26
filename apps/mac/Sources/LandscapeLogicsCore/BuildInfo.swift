import Foundation

/// Which build of the app this is, so a capture (and a screenshot of the window) says exactly what made it.
/// scripts/build-app.sh stamps the commit, build number and date into Info.plist; a build run straight from
/// Xcode or `swift run` has none of them and says "dev build".
public enum BuildInfo {
    private static func info(_ key: String) -> String? {
        guard let v = Bundle.main.object(forInfoDictionaryKey: key) as? String, !v.isEmpty else { return nil }
        return v
    }

    public static var version: String { info("CFBundleShortVersionString") ?? "0" }
    /// Commits on main when built (from `git rev-list --count HEAD`).
    public static var build: String? { info("CFBundleVersion") }
    /// Short git commit, with "+changes" when the working tree had uncommitted changes.
    public static var commit: String? { info("GWGitCommit") }
    /// ISO 8601 build time.
    public static var builtAt: String? { info("GWBuildDate") }

    /// "0.1 (build 812, c02b278, Dec 11 2026)", or "0.1 (dev build)".
    public static var short: String {
        guard let commit else { return "\(version) (dev build)" }
        var parts: [String] = []
        if let build { parts.append("build \(build)") }
        parts.append(commit)
        if let builtAt, let date = ISO8601DateFormatter().date(from: builtAt) {
            let f = DateFormatter()
            f.dateFormat = "MMM d yyyy"
            f.locale = Locale(identifier: "en_US_POSIX")
            parts.append(f.string(from: date))
        }
        return "\(version) (\(parts.joined(separator: ", ")))"
    }

    /// What the shared capture engine records as the capture's generator (CaptureGenerator in captureReport.ts).
    public static var generator: [String: Any] {
        var g: [String: Any] = ["app": "Landscape Logics for Mac", "version": version]
        if let build { g["build"] = build }
        if let commit { g["commit"] = commit }
        if let builtAt { g["builtAt"] = builtAt }
        // Where the app ran from (~/Applications or /Applications), to tell two installed copies apart.
        let path = Bundle.main.bundleURL.path
        let home = NSHomeDirectory()
        g["location"] = path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
        return g
    }
}
