// Saved camera views and the video storyboard (same JSON as the web app's cameras and storyboard).

import Foundation

public struct SavedCamera: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// 3D coordinates (x, height, -y).
    public var position: [Double]
    public var target: [Double]
    public var fov: Double
    public var time: Double?
    public var sunDate: String?
    public var realSun: Bool?
    public var thumb: String?
    public init(id: String, name: String, position: [Double], target: [Double], fov: Double, time: Double? = nil, thumb: String? = nil, sunDate: String? = nil, realSun: Bool? = nil) {
        self.id = id; self.name = name; self.position = position; self.target = target; self.fov = fov; self.time = time; self.thumb = thumb; self.sunDate = sunDate; self.realSun = realSun
    }
}

public struct VideoKey: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var position: [Double]
    public var target: [Double]
    public var fov: Double
    /// Seconds moving from this key to the next.
    public var duration: Double
    /// Seconds held at this key first.
    public var hold: Double
    /// smooth, linear, cut or fade
    public var transition: String
    public var time: Double?
    public var text: String?
    public var thumb: String?
    public init(id: String, position: [Double], target: [Double], fov: Double, duration: Double = 4, hold: Double = 1, transition: String = "smooth",
                time: Double? = nil, text: String? = nil, thumb: String? = nil) {
        self.id = id; self.position = position; self.target = target; self.fov = fov; self.duration = duration; self.hold = hold
        self.transition = transition; self.time = time; self.text = text; self.thumb = thumb
    }
}

public struct Storyboard: Codable, Equatable, Sendable {
    public var keys: [VideoKey] = []
    /// 720p, 1080p or 1440p
    public var resolution = "1080p"
    public var fps = 30
    public var music: String?
    public var musicName: String?
    public var titleText: String?
    public init() {}

    public var pixelSize: (Int, Int) {
        switch resolution {
        case "720p": (1280, 720)
        case "1440p": (2560, 1440)
        default: (1920, 1080)
        }
    }

    /// Total length in seconds.
    public var duration: Double {
        guard !keys.isEmpty else { return 0 }
        return keys.reduce(0) { $0 + $1.hold } + keys.dropLast().reduce(0) { $0 + $1.duration }
    }

    public struct Frame: Sendable {
        public var position: [Double]
        public var target: [Double]
        public var fov: Double
        public var time: Double?
        /// 0 = normal, 1 = black (fade transitions).
        public var fade: Double
        public var caption: String?
    }

    /// Camera, time of day, fade and caption at a moment in the video.
    public func frame(at t: Double) -> Frame? {
        guard let first = keys.first else { return nil }
        func lerp(_ a: [Double], _ b: [Double], _ k: Double) -> [Double] { zip(a, b).map { $0 + ($1 - $0) * k } }
        var clock = 0.0
        for (i, k) in keys.enumerated() {
            if t < clock + k.hold || i == keys.count - 1 {
                return Frame(position: k.position, target: k.target, fov: k.fov, time: k.time, fade: 0, caption: k.text)
            }
            clock += k.hold
            let next = keys[i + 1]
            if t < clock + k.duration {
                let f = k.duration > 0 ? (t - clock) / k.duration : 1
                switch k.transition {
                case "cut":
                    return Frame(position: next.position, target: next.target, fov: next.fov, time: next.time, fade: 0, caption: next.text)
                case "fade":
                    let src = f < 0.5 ? k : next
                    return Frame(position: src.position, target: src.target, fov: src.fov, time: src.time, fade: 1 - abs(2 * f - 1), caption: nil)
                default:
                    let e = k.transition == "linear" ? f : (f < 0.5 ? 2 * f * f : 1 - pow(-2 * f + 2, 2) / 2)
                    var time: Double?
                    if let a = k.time ?? next.time { time = a + ((next.time ?? a) - a) * e }
                    return Frame(position: lerp(k.position, next.position, e), target: lerp(k.target, next.target, e), fov: k.fov + (next.fov - k.fov) * e, time: time, fade: 0, caption: nil)
                }
            }
            clock += k.duration
        }
        return Frame(position: first.position, target: first.target, fov: first.fov, time: first.time, fade: 0, caption: nil)
    }
}

extension Project {
    public var savedCameras: [SavedCamera] {
        get { (try? JSONDecoder().decode([SavedCamera].self, from: JSONEncoder().encode(cameras))) ?? [] }
        set { cameras = (try? JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(newValue))) ?? .array([]) }
    }

    public var storyboardModel: Storyboard {
        get { (try? JSONDecoder().decode(Storyboard.self, from: JSONEncoder().encode(storyboard))) ?? Storyboard() }
        set { storyboard = (try? JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(newValue))) ?? storyboard }
    }
}
