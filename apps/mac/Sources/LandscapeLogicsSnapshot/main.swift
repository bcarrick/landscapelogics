// landscapelogics-snapshot: renders Apple Maps snapshots for Property Capture in its own process, so a
// crash inside MapKit's renderer can't take the app down. Reads one JSON SnapshotRequest per line on
// stdin and answers each with one JSON SnapshotResult line on stdout. Exits when stdin closes.

import AppKit
import Foundation
import LandscapeLogicsCore

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
// If the app goes away while a render is stuck (so stdin's end is never read), exit anyway.
let parent = getppid()
Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in if getppid() != parent { exit(0) } }
Task { @MainActor in
    let decoder = JSONDecoder(), encoder = JSONEncoder()
    do {
        for try await line in FileHandle.standardInput.bytes.lines {
            guard let data = line.data(using: .utf8), let request = try? decoder.decode(SnapshotRequest.self, from: data) else { continue }
            let result = await SnapshotRenderer.render(request)
            guard var out = try? encoder.encode(result) else { continue }
            out.append(0x0A)
            try? FileHandle.standardOutput.write(contentsOf: out)
        }
    } catch {}
    exit(0)
}
app.run()
