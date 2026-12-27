import Foundation

/// 파일에서 읽은 촬영 정보. 플랫폼별 읽기 코드가 채우고, 믿을지는 여기서 정한다.
public struct CaptureMetadata: Hashable, Codable, Sendable {
    /// 카메라가 기록한 촬영 시각. EXIF의 "2024:05:01 19:30:00"이나 ISO 8601 형태.
    public var originalDate: String?
    /// 촬영 기기. 비어 있으면 화면 저장이나 재인코딩을 거친 파일일 수 있다.
    public var cameraModel: String?
    /// 사진 보관함이 알려 주는 생성일. 내려받은 파일은 저장한 날인 경우가 많다.
    public var libraryDate: Day?

    public init(originalDate: String? = nil, cameraModel: String? = nil, libraryDate: Day? = nil) {
        self.originalDate = originalDate
        self.cameraModel = cameraModel
        self.libraryDate = libraryDate
    }

    /// 촬영 기기와 촬영 시각이 함께 있을 때만 촬영일로 인정한다.
    public var evidence: [Evidence] {
        var result: [Evidence] = []
        if let day = originalDate.flatMap(Self.day), day >= Day(2000, 1, 1)! {
            if let camera = cameraModel?.trimmingCharacters(in: .whitespaces), !camera.isEmpty {
                result.append(Evidence(kind: .originalCapture, range: DayRange(on: day), note: "촬영 기기: \(camera)"))
            } else {
                result.append(Evidence(kind: .file, range: DayRange(on: day), note: "촬영 기기 정보가 없는 날짜"))
            }
        }
        if let libraryDate {
            result.append(Evidence(kind: .file, range: DayRange(on: libraryDate), note: "사진 보관함의 날짜"))
        }
        return result
    }

    /// 기록된 현지 날짜를 그대로 쓴다. 시간대를 바꾸면 하루가 어긋날 수 있다.
    static func day(_ text: String) -> Day? {
        let date = text.prefix(10)
        guard date.count == 10 else { return nil }
        return Day(date.replacingOccurrences(of: ":", with: "-"))
    }
}
