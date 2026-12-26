import AVFoundation
import CoreLocation
import CoreMotion
import Foundation
import Network
import Speech

// MARK: - Location

final class FieldLocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var fix: Fix?
    @Published var gpsError: String = ""
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 1.0
    }

    func start() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            gpsError = ""
            manager.startUpdatingLocation()
        case .denied, .restricted:
            gpsError = "Location permission is off"
        @unknown default:
            break
        }
    }

    func stop() {
        manager.stopUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        start()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last, loc.horizontalAccuracy >= 0 else { return }
        DispatchQueue.main.async {
            self.gpsError = ""
            self.fix = Fix(
                point: [loc.coordinate.longitude, loc.coordinate.latitude],
                accuracy: loc.horizontalAccuracy,
                altitude: loc.verticalAccuracy >= 0 ? loc.altitude : nil,
                time: loc.timestamp.timeIntervalSince1970 * 1000.0
            )
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        DispatchQueue.main.async {
            if self.fix == nil {
                self.gpsError = "GPS signal unavailable"
            }
        }
    }
}

// MARK: - Motion (Compass heading + look-down tilt)

final class FieldMotionMonitor: ObservableObject {
    @Published var pose = OrientationPose(heading: nil, lookDown: nil, reference: nil)
    private let motion = CMMotionManager()

    func start() {
        guard motion.isDeviceMotionAvailable else { return }
        let supported = CMMotionManager.availableAttitudeReferenceFrames()
        let frame: CMAttitudeReferenceFrame
        let reference: String?
        if supported.contains(.xTrueNorthZVertical) {
            frame = .xTrueNorthZVertical
            reference = "true"
        } else if supported.contains(.xMagneticNorthZVertical) {
            frame = .xMagneticNorthZVertical
            reference = "magnetic"
        } else {
            frame = .xArbitraryZVertical
            reference = nil
        }
        motion.deviceMotionUpdateInterval = 0.12
        motion.startDeviceMotionUpdates(using: frame, to: .main) { [weak self] reading, _ in
            guard let self, let reading else { return }
            let m = reading.attitude.rotationMatrix
            let north = -m.m31
            let east = m.m32
            let vertical = min(1.0, max(-1.0, m.m33))
            let deg = 180.0 / Double.pi
            let lookDown = asin(vertical) * deg
            var heading: Double?
            var ref: String?
            if let reference, reading.magneticField.accuracy != .uncalibrated, hypot(north, east) > 0.08 {
                heading = (atan2(east, north) * deg + 360.0).truncatingRemainder(dividingBy: 360.0)
                ref = reference
            }
            self.pose = OrientationPose(heading: heading, lookDown: lookDown, reference: ref)
        }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        pose = OrientationPose(heading: nil, lookDown: nil, reference: nil)
    }
}

// MARK: - Network

final class FieldNetworkMonitor: ObservableObject {
    @Published var isOnline: Bool = true
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "app.landscapelogics.field.network")

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                self?.isOnline = path.status == .satisfied
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}

// MARK: - Voice Memo Recorder & Player

final class FieldAudioRecorder: NSObject, ObservableObject {
    @Published var isRecording = false
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?

    func startRecording(to url: URL) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder?.record()
        isRecording = true
    }

    func stopRecording() {
        recorder?.stop()
        recorder = nil
        isRecording = false
    }

    func play(url: URL) throws {
        player?.stop()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
        player = try AVAudioPlayer(contentsOf: url)
        player?.play()
    }
}

// MARK: - On-device Offline English Speech Transcription

enum FieldSpeechTranscriber {
    static var supportsOnDevice: Bool {
        SFSpeechRecognizer(locale: Locale(identifier: "en-US"))?.supportsOnDeviceRecognition ?? false
    }

    static func transcribeOffline(audioURL: URL) async throws -> String {
        let auth = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status)
            }
        }
        guard auth == .authorized else {
            throw NSError(domain: "FieldSpeech", code: 1, userInfo: [NSLocalizedDescriptionKey: "Enable Speech Recognition permission in Settings for offline transcription."])
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable else {
            throw NSError(domain: "FieldSpeech", code: 2, userInfo: [NSLocalizedDescriptionKey: "English speech recognition is unavailable on this device."])
        }
        let request = SFSpeechURLRecognitionRequest(url: audioURL)
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        } else {
            throw NSError(domain: "FieldSpeech", code: 3, userInfo: [NSLocalizedDescriptionKey: "On-device offline English dictation is not downloaded on this iPhone yet. Enable Dictation in iOS Settings → General → Keyboard."])
        }
        return try await withCheckedThrowingContinuation { cont in
            var resumed = false
            recognizer.recognitionTask(with: request) { result, error in
                if let error, !resumed {
                    resumed = true
                    cont.resume(throwing: error)
                } else if let result, result.isFinal, !resumed {
                    resumed = true
                    cont.resume(returning: result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
    }
}
