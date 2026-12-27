import Foundation

/// 촬영 시기를 판단한 근거 하나.
public struct Evidence: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// 사용자가 알려 준 시기. 다른 모든 근거보다 우선한다.
        case user
        /// 신뢰할 수 있는 원본 촬영 정보.
        case originalCapture
        /// 공개된 행사, 방송, 공연 일정과의 일치.
        case event
        /// 머리, 의상, 배경 등 화면에서 읽은 특징.
        case visual
        /// 자막, 로고, 워터마크.
        case onScreenText
        /// 파일 이름에 적힌 날짜. 촬영일이거나 게시일일 수 있어 추정에만 쓴다.
        case fileName
        /// 게시된 날. 그날 이전에 촬영되었다는 뜻일 뿐이다.
        case posted
        /// 파일 생성일이나 저장일. 기록만 하고 판단에는 쓰지 않는다.
        case file
    }

    public let kind: Kind
    public let range: DayRange
    public let note: String
    public let source: URL?

    /// `posted`에 넘긴 기간은 마지막 날만 의미가 있으므로 시작을 비운다.
    public init(kind: Kind, range: DayRange, note: String, source: URL? = nil) {
        self.kind = kind
        self.range = kind == .posted ? DayRange(earliest: nil, latest: range.latest)! : range
        self.note = note
        self.source = source
    }
}

public enum Confidence: String, Codable, Sendable {
    /// 확정
    case confirmed
    /// 높은 확신
    case high
    /// 추정
    case estimated
    /// 보류
    case onHold
}

/// 자료 하나의 촬영 시기 기록. 기간과 확신 단계는 저장하지 않고 근거에서 계산한다.
/// AI가 스스로 매긴 점수는 받지 않는다. 점수와 실제 정확도가 다르기 때문이다.
public struct TimingRecord: Hashable, Codable, Sendable {
    public let assetID: AssetID
    public var evidence: [Evidence]
    public var event: String?
    /// 같은 자리에서 촬영된 자료끼리 공유하는 이름.
    public var shoot: String?

    public init(assetID: AssetID, evidence: [Evidence] = [], event: String? = nil, shoot: String? = nil) {
        self.assetID = assetID
        self.evidence = evidence
        self.event = event
        self.shoot = shoot
    }

    /// 근거를 모두 만족하는 기간. 근거끼리 모순되거나 근거가 없으면 nil이다.
    public var range: DayRange? {
        let usable = usableEvidence
        guard let first = usable.first else { return nil }
        return usable.dropFirst().reduce(first.range) { $0?.intersection($1.range) }
    }

    public var hasConflict: Bool { !usableEvidence.isEmpty && range == nil }

    public var confidence: Confidence {
        guard let range, range.isBounded else { return .onHold }
        let kinds = Set(usableEvidence.map(\.kind))
        if range.isSingleDay, kinds.contains(.user) || kinds.contains(.originalCapture) { return .confirmed }
        if kinds.contains(.user) { return .high }
        return kinds.subtracting([.posted]).count >= 2 ? .high : .estimated
    }

    private var usableEvidence: [Evidence] {
        let user = evidence.filter { $0.kind == .user }
        return user.isEmpty ? evidence.filter { $0.kind != .file } : user
    }
}

/// 사용자가 알려 준 선후 관계.
public struct Precedence: Hashable, Codable, Sendable {
    public let earlier: AssetID
    public let later: AssetID
    public init(earlier: AssetID, later: AssetID) {
        self.earlier = earlier
        self.later = later
    }
}
