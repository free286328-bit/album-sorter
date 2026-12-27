import Foundation

/// 파일 이름이나 화면 속 글자에 적힌 날짜를 찾는다. 연도가 없는 날짜는 추측하지 않는다.
public enum DateText {
    /// 이보다 이른 날짜는 번호나 시각을 잘못 읽은 것으로 본다.
    static let earliest = Day(2010, 1, 1)!

    private enum Part { case year, month, day, monthName }

    /// 앞의 형식부터 찾고, 찾은 글자는 지워 다음 형식이 다시 읽지 않게 한다.
    private static let patterns: [(NSRegularExpression, [Part])] = [
        // 화면 기록 파일의 "12-28-2026 11-05-22". 뒤의 시각을 날짜로 읽지 않도록 함께 지운다.
        (#"(?<!\d)(\d{1,2})-(\d{1,2})-(20\d{2})\s\d{1,2}-\d{2}-\d{2}(?!\d)"#, [.month, .day, .year]),
        // 2023.04.15, 2023-4-15, 2023년 4월 15일
        (#"(?<!\d)(20\d{2})\s?[.\-/_년]\s?(\d{1,2})\s?[.\-/_월]\s?(\d{1,2})(?!\d)"#, [.year, .month, .day]),
        // 20230415, 20230415_190512
        (#"(?<!\d)(20\d{2})(\d{2})(\d{2})(?:[_\-]?\d{6,9})?(?!\d)"#, [.year, .month, .day]),
        // 23.04.15
        (#"(?<![\d.])(\d{2})[.\-/](\d{2})[.\-/](\d{2})(?![\d.]\d)"#, [.year, .month, .day]),
        // 230415
        (#"(?<!\d)(\d{2})(\d{2})(\d{2})(?!\d)"#, [.year, .month, .day]),
        // April 15, 2023
        (#"(?i)\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(20\d{2})\b"#,
         [.monthName, .day, .year]),
        // 15 April 2023
        (#"(?i)\b(\d{1,2})(?:st|nd|rd|th)?\s+(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?,?\s+(20\d{2})\b"#,
         [.day, .monthName, .year]),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    public static func days(in text: String, upTo today: Day) -> Set<Day> {
        // 무작위로 만든 이름에도 여섯 자리 숫자가 나온다.
        var rest = text.replacingOccurrences(
            of: "[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}", with: " ", options: .regularExpression
        )
        var result: Set<Day> = []
        for (pattern, parts) in patterns {
            let source = rest as NSString
            for match in pattern.matches(in: rest, range: NSRange(location: 0, length: source.length)).reversed() {
                var (year, month, day) = (0, 0, 0)
                for (index, part) in parts.enumerated() {
                    let value = source.substring(with: match.range(at: index + 1))
                    switch part {
                    case .year: year = Int(value)! + (value.count == 2 ? 2000 : 0)
                    case .month: month = Int(value)!
                    case .day: day = Int(value)!
                    case .monthName: month = months.firstIndex(of: value.lowercased())! + 1
                    }
                }
                if let found = Day(year, month, day), found >= earliest, found <= today { result.insert(found) }
                rest = (rest as NSString).replacingCharacters(in: match.range, with: " | ")
            }
        }
        return result
    }

    /// 저장하거나 전송한 시각으로 이름을 붙이는 프로그램의 파일인지.
    static func isNamedWhenSaved(_ fileName: String) -> Bool {
        let name = fileName.lowercased()
        return ["kakaotalk", "screenshot", "스크린샷", "화면 캡처", "screen recording", "screenrecording", "화면 기록", "화면_기록",
                "photo_20", "video_20", "whatsapp", "signal-", "received_", "line_"].contains { name.contains($0) }
    }
}
