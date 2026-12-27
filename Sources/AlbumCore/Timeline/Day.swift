import Foundation

/// 시간대에 흔들리지 않는 달력 날짜. "2024-05-01" 형태로 저장한다.
public struct Day: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    /// 1970-01-01부터 센 날 수.
    let number: Int

    init(number: Int) { self.number = number }

    public init?(_ year: Int, _ month: Int, _ day: Int) {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        number = era * 146_097 + yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear - 719_468
        guard components == (year, month, day) else { return nil }
    }

    public init?(_ text: String) {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        self.init(parts[0], parts[1], parts[2])
    }

    public static func < (a: Day, b: Day) -> Bool { a.number < b.number }

    public var description: String {
        let (year, month, day) = components
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private var components: (Int, Int, Int) {
        let z = number + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let mp = (5 * dayOfYear + 2) / 153
        let month = mp < 10 ? mp + 3 : mp - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, dayOfYear - (153 * mp + 2) / 5 + 1)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let day = Day(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "날짜 형식이 아닙니다")
        }
        self = day
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// 촬영되었을 수 있는 기간. 한쪽을 모르면 비워 둔다.
public struct DayRange: Hashable, Codable, Sendable {
    public let earliest: Day?
    public let latest: Day?

    public init?(earliest: Day?, latest: Day?) {
        if let earliest, let latest, latest < earliest { return nil }
        self.earliest = earliest
        self.latest = latest
    }

    public init(on day: Day) {
        earliest = day
        latest = day
    }

    /// 아는 데까지만 적은 날짜. 월이나 일을 모르면 그 해나 그 달 전체가 된다.
    public init?(year: Int, month: Int?, day: Int?) {
        guard let first = Day(year, month ?? 1, day ?? 1) else { return nil }
        if month != nil, day != nil {
            self.init(on: first)
        } else {
            guard day == nil else { return nil }
            let next = month.map { $0 == 12 ? Day(year + 1, 1, 1)! : Day(year, $0 + 1, 1)! } ?? Day(year + 1, 1, 1)!
            self.init(earliest: first, latest: Day(number: next.number - 1))
        }
    }

    public var isSingleDay: Bool { earliest != nil && earliest == latest }
    public var isBounded: Bool { earliest != nil && latest != nil }

    var low: Int { earliest?.number ?? .min }
    var high: Int { latest?.number ?? .max }
    var middle: Int? { isBounded ? (low + high) / 2 : nil }

    public func intersection(_ other: DayRange) -> DayRange? {
        DayRange(
            earliest: [earliest, other.earliest].compactMap { $0 }.max(),
            latest: [latest, other.latest].compactMap { $0 }.min()
        )
    }

    /// 두 기간이 겹치지 않아 선후가 분명할 때만 참이다.
    public func isDefinitelyBefore(_ other: DayRange) -> Bool { high < other.low }
}
