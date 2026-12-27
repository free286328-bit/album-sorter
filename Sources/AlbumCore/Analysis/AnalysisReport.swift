import Foundation

/// 분석 결과를 숫자로 정리한 것. 사진, 파일 이름, 화면에서 읽은 글자는 담지 않는다.
public struct AnalysisReport: Equatable, Sendable {
    public let total: Int
    public let analyzed: Int
    public let failed: Int
    public let confidences: [Confidence: Int]
    /// 근거 종류마다 그 근거가 있는 자료의 수.
    public let evidence: [Evidence.Kind: Int]
    public let conflicts: Int
    public let duplicateGroups: Int
    /// 둘 이상 모인 비슷한 장면의 묶음 크기. 큰 것부터 나열한다.
    public let groupSizes: [Int]
    public let ungrouped: Int
    /// 가까운 쌍부터 세어 0, 0.5, 1.5, 4, 25, 50, 100% 위치의 거리. 묶는 기준이 알맞은지 볼 때 쓴다.
    public let distances: [Float]
    /// 글자를 종류만 남긴 파일 이름의 모양과 개수. 많은 것부터 나열한다.
    public let nameShapes: [(shape: String, count: Int)]

    public init(
        order: [AssetID], entries: [AssetID: AnalysisEntry], records: [TimingRecord],
        groups: [SceneGroup], duplicates: [DuplicateGroup], sortedDistances: [Float] = []
    ) {
        let known = order.compactMap { entries[$0] }
        total = order.count
        analyzed = known.filter { $0.result != nil }.count
        failed = known.filter { $0.result == nil }.count
        confidences = Dictionary(records.map { ($0.confidence, 1) }, uniquingKeysWith: +)
        evidence = Dictionary(records.flatMap { Set($0.evidence.map(\.kind)) }.map { ($0, 1) }, uniquingKeysWith: +)
        conflicts = records.filter(\.hasConflict).count
        duplicateGroups = duplicates.count
        groupSizes = groups.map(\.items.count).filter { $0 > 1 }.sorted(by: >)
        distances = [0, 0.005, 0.015, 0.04, 0.25, 0.5, 1].map { SceneGrouper.limit(sortedDistances, fraction: $0) }
        ungrouped = groups.filter { $0.items.count == 1 }.count
        nameShapes = Dictionary(known.compactMap { $0.result?.fileName }.map { (Self.shape($0), 1) }, uniquingKeysWith: +)
            .sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { (shape: $0.key, count: $0.value) }
    }

    public var text: String {
        let grouped = groupSizes.reduce(0, +)
        return """
        전체 \(total), 분석함 \(analyzed), 실패 \(failed)
        확정 \(confidences[.confirmed] ?? 0), 높은 확신 \(confidences[.high] ?? 0), \
        추정 \(confidences[.estimated] ?? 0), 보류 \(confidences[.onHold] ?? 0) (모순 \(conflicts))
        근거: \(evidence.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue) \($0.value)" }.joined(separator: ", "))
        묶음 \(groupSizes.count)개에 \(grouped), 혼자 \(ungrouped), 큰 묶음 \(groupSizes.prefix(10).map(String.init).joined(separator: " "))
        장면 거리: \(distances.map { String(format: "%.2f", $0) }.joined(separator: " "))
        중복 묶음 \(duplicateGroups)
        파일 이름: \(nameShapes.prefix(12).map { "\($0.shape) \($0.count)" }.joined(separator: ", "))
        """
    }

    public static func == (a: Self, b: Self) -> Bool { a.text == b.text }

    /// "IMG_1234.JPG"를 "A3_04.A3"으로 바꾼다.
    static func shape(_ name: String) -> String {
        var runs: [(kind: Character, count: Int)] = []
        for character in name {
            let kind: Character = character.isNumber ? "0" : character.isLetter ? (character.isASCII ? "A" : "가") : character
            if runs.last?.kind == kind { runs[runs.count - 1].count += 1 } else { runs.append((kind, 1)) }
        }
        return runs.map { $0.count == 1 && !"0A가".contains($0.kind) ? "\($0.kind)" : "\($0.kind)\($0.count)" }.joined()
    }
}
