import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

struct CameraCaptureSheet: View {
    let title: String
    let fix: Fix?
    let palette: FieldPalette
    let onCaptured: (Data, Fix?, OrientationPose) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var motion = FieldMotionMonitor()
    @StateObject private var camera = NativeCameraController()
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var errorMessage = ""

    var body: some View {
        ZStack {
            palette.bg.ignoresSafeArea()
            VStack(spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("FIELD PHOTO")
                            .font(.caption2.bold())
                            .foregroundColor(palette.accentDot)
                        Text(title)
                            .font(.headline)
                            .foregroundColor(palette.ink)
                    }
                    Spacer()
                    Button("Close") { dismiss() }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(palette.secondaryBg)
                        .foregroundColor(palette.secondaryInk)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                ZStack {
                    if camera.isReady {
                        CameraPreviewRepresentable(session: camera.session)
                    } else {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(palette.well)
                            .overlay(
                                VStack(spacing: 8) {
                                    Image(systemName: "camera")
                                        .font(.largeTitle)
                                        .foregroundColor(palette.muted)
                                    Text(camera.statusText)
                                        .font(.caption)
                                        .foregroundColor(palette.muted)
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal)
                                }
                            )
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .frame(maxHeight: .infinity)

                // Live sensor telemetry bar
                HStack(spacing: 10) {
                    Text(fix.map { "GPS ±\(Int($0.accuracy.rounded())) m" } ?? "GPS unavailable")
                    Text("·")
                    if let hdg = motion.pose.heading {
                        Text("\(Int(hdg.rounded()))° \(motion.pose.reference ?? "")")
                    } else {
                        Text("Heading unavailable")
                    }
                    if let tilt = motion.pose.lookDown {
                        Text("· \(Int(tilt.rounded()))° tilt")
                    }
                }
                .font(.caption)
                .foregroundColor(palette.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(palette.raised)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                if !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundColor(palette.dangerInk)
                        .padding(8)
                        .background(palette.dangerBg)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                HStack(spacing: 10) {
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Text("Attach image")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(palette.secondaryBg)
                            .foregroundColor(palette.secondaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    Button {
                        let pose = motion.pose
                        camera.capturePhoto { result in
                            switch result {
                            case .success(let data):
                                onCaptured(data, fix, pose)
                                dismiss()
                            case .failure(let err):
                                errorMessage = err.localizedDescription
                            }
                        }
                    } label: {
                        Text("Take photo")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(palette.primaryBg)
                            .foregroundColor(palette.primaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(!camera.isReady)
                }
            }
            .padding(16)
        }
        .preferredColorScheme(palette.colorScheme)
        .tint(palette.accentDot)
        .onAppear {
            motion.start()
            camera.start()
        }
        .onDisappear {
            motion.stop()
            camera.stop()
        }
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            Task {
                if let raw = try? await item.loadTransferable(type: Data.self),
                   let img = UIImage(data: raw),
                   let jpg = img.jpegData(compressionQuality: 0.85) {
                    await MainActor.run {
                        onCaptured(jpg, nil, OrientationPose(heading: nil, lookDown: nil, reference: nil))
                        dismiss()
                    }
                }
            }
        }
    }
}

private final class NativeCameraController: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    @Published var isReady = false
    @Published var statusText = "Starting camera…"
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private var completion: ((Result<Data, Error>) -> Void)?

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if granted { self.configure() }
                    else { self.statusText = "Camera permission is off. Use Attach image or enable Camera in Settings." }
                }
            }
        default:
            statusText = "Camera permission is off. Use Attach image or enable Camera in Settings."
        }
    }

    private func configure() {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                DispatchQueue.main.async {
                    self.statusText = "No back camera available on this simulator. Use Attach image to test photos."
                }
                return
            }
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo
            if self.session.canAddInput(input) { self.session.addInput(input) }
            if self.session.canAddOutput(self.output) { self.session.addOutput(self.output) }
            self.session.commitConfiguration()
            self.session.startRunning()
            DispatchQueue.main.async { self.isReady = true }
        }
    }

    func stop() {
        DispatchQueue.global(qos: .userInitiated).async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func capturePhoto(_ completion: @escaping (Result<Data, Error>) -> Void) {
        self.completion = completion
        let settings = AVCapturePhotoSettings()
        output.capturePhoto(with: settings, delegate: self)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            completion?(.failure(error))
            return
        }
        if let data = photo.fileDataRepresentation() {
            completion?(.success(data))
        } else {
            completion?(.failure(NSError(domain: "Camera", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not read photo data."])))
        }
    }
}

private struct CameraPreviewRepresentable: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> PreviewUIView {
        let v = PreviewUIView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspectFill
        return v
    }
    func updateUIView(_ uiView: PreviewUIView, context: Context) {}

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
