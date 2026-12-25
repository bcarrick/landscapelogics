import Foundation

public struct NumberedFieldPhoto: Equatable, Sendable, Identifiable {
    public let number: Int
    public let media: ShowroomMedia
    public var id: String { "\(number)-\(media.projectID)-\(media.id)" }
}

public enum FieldPhotoMapper {
    private static let pattern = try! NSRegularExpression(pattern: #"(?i)\b(?:photo|image|img)[\s#:_-]*0*(\d{1,3})\b"#)

    public static func map(summary: FieldSummaryCard, media: [ShowroomMedia]) -> [NumberedFieldPhoto] {
        let referenced = Set(numbers(in: summary.text))
        guard !referenced.isEmpty else { return [] }
        var unique: [Int: ShowroomMedia] = [:]
        for item in media {
            guard let number = numbers(in: item.name).first ?? numbers(in: item.id).first,
                  referenced.contains(number), unique[number] == nil else { continue }
            unique[number] = item
        }
        return unique.keys.sorted().compactMap { number in
            unique[number].map { NumberedFieldPhoto(number: number, media: $0) }
        }
    }

    private static func numbers(in value: String) -> [Int] {
        let range = NSRange(value.startIndex..., in: value)
        return pattern.matches(in: value, range: range).compactMap { match in
            guard match.numberOfRanges > 1, let capture = Range(match.range(at: 1), in: value) else { return nil }
            return Int(value[capture])
        }
    }
}
