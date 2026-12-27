import Foundation

/// 트위터(X)에서 받은 파일의 이름에서 올라온 날을 알아낸다. 촬영은 그날이거나 그보다 앞선다.
///
/// 트위터의 번호는 앞 42비트가 시각이다. 사진 주소의 15글자는 그 번호를 base64로 적은 것이다.
/// 이 규칙은 공식 문서에 없으며, 공개된 API 응답 예시로 번호가 일치하는 것을 확인했다.
public enum PostedDate {
    private static let epoch = 1_288_834_974_657
    /// 사진 주소의 15글자. 열 번째 글자는 번호의 일련 부분이라 실제로는 늘 A다. 우연히 비슷한 글자를 거른다.
    private static let mediaName = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])[A-Za-z0-9_\-]{9}A[A-Za-z0-9_\-]{5}(?![A-Za-z0-9])"#
    )
    /// 게시물 번호.
    private static let postNumber = try! NSRegularExpression(pattern: #"(?<!\d)\d{18,19}(?!\d)"#)

    public static func day(fileName: String, upTo today: Day) -> Day? {
        let name = fileName as NSString
        let whole = NSRange(location: 0, length: name.length)
        let fromPost = postNumber.matches(in: fileName, range: whole).compactMap { Int(name.substring(with: $0.range)) }
        let fromMedia = mediaName.matches(in: fileName, range: whole).compactMap { number(name.substring(with: $0.range)) }
        return (fromPost + fromMedia).compactMap(day).filter { $0 >= DateText.earliest && $0 <= today }.min()
    }

    static func number(_ media: String) -> Int? {
        let base64 = media.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "="
        guard let bytes = Data(base64Encoded: base64), bytes.count == 11 else { return nil }
        return Int(exactly: bytes.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
    }

    /// 한국 시간으로 며칠인지.
    private static func day(_ number: Int) -> Day {
        let seconds = ((number >> 22) + epoch) / 1000 + 9 * 3600
        return Day(number: seconds / 86_400)
    }
}
