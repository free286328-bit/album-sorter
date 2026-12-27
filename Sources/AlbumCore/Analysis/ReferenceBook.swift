import Foundation

/// 출처가 있는 활동 시기 자료. 앱에 넣지 않고 사용자가 파일로 불러온다.
public struct ReferenceBook: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public let id: String
        public let name: String
        /// 활동 기간이나 머리 모양이 이어진 기간은 "period"다.
        public let kind: String
        public let start: Day
        public let end: Day
        /// 그 모습이었을 수 있는 기간. start와 end는 자료로 확인한 첫날과 마지막 날이라 실제보다 좁다.
        public let possibleStart: Day?
        public let possibleEnd: Day?
        public let keywords: [String]?
        public let hair: String?
        public let outfit: String?
        public let place: String?
        public let sources: [URL]
        public let certainty: String?
        /// 고를 때 보여 줄 주의 사항.
        public let note: String?

        public var range: DayRange {
            DayRange(earliest: min(start, possibleStart ?? start), latest: max(end, possibleEnd ?? end))!
        }
        public var isPeriod: Bool { kind == "period" }
    }

    static let schema = 1

    public let schema: Int
    /// 시작일 순서.
    public let entries: [Entry]

    public init(_ data: Data) throws {
        let book = try JSONDecoder().decode(Self.self, from: data)
        guard book.schema == Self.schema else { throw StoreError.unsupportedSchema(book.schema) }
        guard book.entries.allSatisfy({ $0.start <= $0.end }), Set(book.entries.map(\.id)).count == book.entries.count
        else { throw StoreError.corrupted }
        schema = book.schema
        entries = book.entries.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    /// `latest` 뒤에 시작한 항목은 촬영 시기가 될 수 없으므로 뺀다.
    public func entries(startingBy latest: Day?) -> [Entry] {
        guard let latest else { return entries }
        return entries.filter { $0.range.low <= latest.number }
    }

    /// 화면에서 읽은 글자에 이름이 나온 항목.
    public func matches(_ screenText: [String]) -> [Entry] {
        let text = screenText.map(Self.plain)
        return entries.filter { entry in
            (entry.keywords ?? []).map(Self.plain).contains { word in
                word.count >= 4 && text.contains { $0.contains(word) }
            }
        }
    }

    /// 맞는 항목이 하나일 때만 근거로 쓴다. 여럿이면 어느 날인지 알 수 없다.
    func evidence(_ screenText: [String]) -> [Evidence] {
        let found = matches(screenText)
        guard found.count == 1, let entry = found.first else { return [] }
        return [Evidence(kind: .event, range: entry.range, note: "화면에 나온 이름: \(entry.name)", source: entry.sources.first)]
    }

    private static func plain(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}
