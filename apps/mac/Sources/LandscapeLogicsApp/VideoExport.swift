// Renders the video storyboard to an H.264 MP4 with AVFoundation: frames from an offscreen scene,
// title and captions, fades, and optional music.

import AppKit
import AVFoundation
import CoreImage
import LandscapeLogicsCore
import ImageIO

@MainActor
enum VideoExport {
    struct Progress { var fraction: Double; var message: String }

    static func render(_ project: Project, to url: URL, cycles: (blender: URL, samples: Int)? = nil, progress: @escaping (Progress) -> Void, cancelled: @escaping () -> Bool) async throws {
        let sb = project.storyboardModel
        guard sb.keys.count >= 1, sb.duration > 0 else { throw ToolError("Add at least one view to the storyboard first.") }
        let (w, h) = sb.pixelSize
        let fps = max(12, min(60, sb.fps))
        let frames = max(1, Int((sb.duration * Double(fps)).rounded()))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LandscapeLogics-Video-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let videoURL = dir.appendingPathComponent("video.mp4")
        let resultURL = dir.appendingPathComponent("result.mp4")
        let size = CGSize(width: w, height: h)
        let poses = (0..<frames).compactMap { sb.frame(at: Double($0) / Double(fps)) }
        func camera(_ fr: Storyboard.Frame) -> Renderers.Camera {
            .init(eye: SIMD3(fr.position.map(Float.init)), target: SIMD3(fr.target.map(Float.init)), fov: Float(fr.fov))
        }
        let scene: OffscreenScene?
        if let cycles {
            let keys = poses.enumerated().map { index, pose in
                PathTraceExport.VideoFrame(camera: camera(pose), hour: pose.time ?? project.env.time, seconds: Double(index) / Double(fps))
            }
            try await PathTraceExport.writeFrames(project, frames: keys, size: size, samples: cycles.samples, blender: cycles.blender,
                                                  directory: dir) { progress(Progress(fraction: 0, message: $0)) }
            scene = nil
        } else {
            progress(Progress(fraction: 0, message: "Preparing the scene…"))
            scene = try await OffscreenScene(project, size: size)
        }

        let writer = try AVAssetWriter(outputURL: videoURL, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: w * h * fps / 6, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ToolError("Couldn't start the video file.") }
        writer.startSession(atSourceTime: .zero)

        defer { if writer.status == .writing { writer.cancelWriting() } }
        for (f, fr) in poses.enumerated() {
            try Task.checkCancellation()
            if cancelled() { throw CancellationError() }
            let t = Double(f) / Double(fps)
            let img: CGImage
            if let scene {
                if let time = fr.time { await scene.setTime(time) }
                scene.setCamera(camera(fr))
                img = try await scene.render(settle: f == 0 ? 4 : 1, seconds: t)
            } else {
                let file = PathTraceExport.frameURL(f, in: dir)
                guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                      let frame = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    throw ToolError("Blender didn’t produce storyboard frame \(f + 1).")
                }
                img = frame
            }
            while !input.isReadyForMoreMediaData {
                if let failure = writer.error { throw failure }
                try await Task.sleep(for: .milliseconds(5))
            }
            guard let pool = adaptor.pixelBufferPool else { throw ToolError("The video encoder isn't ready.") }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let buffer = pb else { throw ToolError("Couldn’t allocate video frame \(f + 1).") }
            draw(img, into: buffer, width: w, height: h, frame: fr, title: sb.titleText, t: t, total: sb.duration)
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else {
                throw writer.error ?? ToolError("Couldn’t encode storyboard frame \(f + 1).")
            }
            if f % 5 == 0 { progress(Progress(fraction: Double(f) / Double(frames) * 0.9, message: "Rendering frame \(f + 1) of \(frames)…")) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let e = writer.error { throw e }
        let completed: URL
        if let music = sb.music {
            progress(Progress(fraction: 0.92, message: "Adding music…"))
            try await addMusic(music, video: videoURL, to: resultURL, duration: Double(poses.count) / Double(fps))
            completed = resultURL
        } else {
            completed = videoURL
        }
        try Task.checkCancellation()
        let manager = FileManager.default
        let staging = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? manager.removeItem(at: staging) }
        let replacement = staging.appendingPathComponent("video.mp4")
        try manager.copyItem(at: completed, to: replacement)
        try Task.checkCancellation()
        if manager.fileExists(atPath: url.path) {
            _ = try manager.replaceItemAt(url, withItemAt: replacement)
        } else {
            try manager.moveItem(at: replacement, to: url)
        }
        progress(Progress(fraction: 1, message: "Done"))
    }

    /// Draws a rendered frame plus fade, title and caption into a pixel buffer.
    private static func draw(_ img: CGImage, into buffer: CVPixelBuffer, width w: Int, height h: Int, frame fr: Storyboard.Frame, title: String?, t: Double, total: Double) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Fade in at the start, out at the end, and through black on fade transitions.
        let edge = min(1, t / 0.6, (total - t) / 0.8)
        let dark = max(fr.fade, 1 - max(0, edge))
        if dark > 0.001 {
            ctx.setFillColor(CGColor(gray: 0, alpha: dark))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        let scale = CGFloat(h) / 1080
        if let title, !title.isEmpty, t < 4.5 {
            let a = CGFloat(min(1, t / 0.8, (4.5 - t) / 0.8))
            text(title, size: 64 * scale, alpha: a, center: CGPoint(x: CGFloat(w) / 2, y: CGFloat(h) * 0.5), width: CGFloat(w))
        }
        if let cap = fr.caption, !cap.isEmpty {
            let pad = 26 * scale
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 34 * scale, weight: .semibold), .foregroundColor: NSColor.white]
            let s = NSAttributedString(string: cap, attributes: attrs)
            let sz = s.size()
            let r = CGRect(x: (CGFloat(w) - sz.width) / 2 - pad, y: 60 * scale, width: sz.width + 2 * pad, height: sz.height + pad)
            NSColor.black.withAlphaComponent(0.5).setFill()
            NSBezierPath(roundedRect: r, xRadius: 10 * scale, yRadius: 10 * scale).fill()
            s.draw(at: CGPoint(x: r.minX + pad, y: r.minY + pad / 2))
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func text(_ s: String, size: CGFloat, alpha: CGFloat, center: CGPoint, width: CGFloat) {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.6 * alpha)
        shadow.shadowBlurRadius = size * 0.25
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: NSColor.white.withAlphaComponent(alpha), .shadow: shadow]
        let a = NSAttributedString(string: s, attributes: attrs)
        let sz = a.size()
        a.draw(at: CGPoint(x: center.x - sz.width / 2, y: center.y - sz.height / 2))
    }

    /// Muxes a music track (data URL) under the video, trimmed to length with a fade-out.
    private static func addMusic(_ dataURL: String, video: URL, to out: URL, duration: Double) async throws {
        guard let comma = dataURL.firstIndex(of: ","), let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])) else {
            try FileManager.default.copyItem(at: video, to: out); return
        }
        let ext = dataURL.contains("audio/mp4") || dataURL.contains("m4a") ? "m4a" : dataURL.contains("wav") ? "wav" : "mp3"
        let audioURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
        try data.write(to: audioURL)
        defer { try? FileManager.default.removeItem(at: audioURL) }
        let comp = AVMutableComposition()
        let vAsset = AVURLAsset(url: video), aAsset = AVURLAsset(url: audioURL)
        let length = CMTime(seconds: duration, preferredTimescale: 600)
        guard let vTrack = try await vAsset.loadTracks(withMediaType: .video).first,
              let vComp = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw ToolError("Couldn't read the rendered video.") }
        try vComp.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: vTrack, at: .zero)
        var mix: AVMutableAudioMix?
        if let aTrack = try await aAsset.loadTracks(withMediaType: .audio).first, let aComp = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let aLen = try await aAsset.load(.duration)
            try aComp.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(aLen, length)), of: aTrack, at: .zero)
            let params = AVMutableAudioMixInputParameters(track: aComp)
            let fadeStart = max(0, duration - 2.5)
            params.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: CMTimeRange(start: CMTime(seconds: fadeStart, preferredTimescale: 600), end: length))
            mix = AVMutableAudioMix()
            mix?.inputParameters = [params]
        }
        guard let export = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw ToolError("Couldn't add the music.") }
        export.audioMix = mix
        try? FileManager.default.removeItem(at: out)
        try await export.export(to: out, as: .mp4)
    }
}
