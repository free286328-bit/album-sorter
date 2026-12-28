import Foundation

/// 그림의 내용을 나타내는 숫자 묶음. 비슷한 장면일수록 거리가 가깝다.
/// 저장 공간을 줄이려고 값 하나를 1바이트로 줄여 둔다.
public struct FeatureVector: Hashable, Codable, Sendable {
    let bytes: Data

    public init?(_ values: [Float]) {
        guard values.allSatisfy(\.isFinite), let largest = values.map(abs).max(), largest > 0, largest.isFinite else { return nil }
        bytes = Data(values.map { UInt8(bitPattern: Int8(($0 / largest * 127).rounded())) })
    }

    /// 길이를 1로 맞춘 값.
    var unit: [Float] {
        let values = bytes.map { Float(Int8(bitPattern: $0)) }
        let length = values.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return values.map { $0 / length }
    }
}

/// 사진 한 장 또는 영상의 한 장면.
public struct SceneFeature: Hashable, Codable, Sendable {
    public let whole: FeatureVector
    /// 가장 크게 나온 사람만 잘라 낸 부분. 배경이 달라도 의상과 머리가 비슷하면 가깝다.
    public let person: FeatureVector?

    public init(whole: FeatureVector, person: FeatureVector?) {
        self.whole = whole
        self.person = person
    }
}

/// 비슷한 장면의 묶음. 같은 날 찍었을 가능성이 있다는 뜻일 뿐이다.
public struct SceneGroup: Equatable, Sendable {
    public let items: [AssetID]
}

public enum SceneGrouper {
    private typealias Vectors = [(whole: [Float], person: [Float]?)]
    /// 거리 분포를 볼 때 쓰는 자료의 최대 수. 쌍의 수는 제곱으로 늘어난다.
    private static let sampleSize = 600

    /// 앨범 안의 모든 쌍을 가까운 순서로 늘어놓은 거리.
    ///
    /// 같은 사람만 모은 앨범은 관계없는 사진끼리도 가깝다. 고정된 기준을 쓰면 전부 한 묶음이 되므로
    /// 그 앨범에서 가장 가까운 몇 퍼센트인지로 기준을 정한다.
    public static func sortedDistances(_ features: [[SceneFeature]]) -> [Float] {
        let usable = features.filter { !$0.isEmpty }
        let step = max(1, (usable.count + sampleSize - 1) / sampleSize)
        let vectors: [Vectors] = stride(from: 0, to: usable.count, by: step).map { index in
            usable[index].map { ($0.whole.unit, $0.person?.unit) }
        }
        var result: [Float] = []
        for (index, vector) in vectors.enumerated() {
            for other in vectors.dropFirst(index + 1) { result.append(distance(vector, other)) }
        }
        return result.sorted()
    }

    /// 가까운 쌍부터 `fraction`만큼을 비슷하다고 볼 때의 거리. `ceiling`을 넘지 않는다.
    public static func limit(_ sortedDistances: [Float], fraction: Double, ceiling: Float = .infinity) -> Float {
        guard !sortedDistances.isEmpty else { return 0 }
        return min(ceiling, sortedDistances[min(sortedDistances.count - 1, Int(Double(sortedDistances.count) * fraction))])
    }

    /// 묶음 전체와의 평균 거리로 비교한다. 이웃끼리만 비슷한 자료가 사슬처럼 이어져 한 묶음이 되는 것을 막는다.
    public static func groups(
        _ items: [(id: AssetID, features: [SceneFeature])], maximumDistance: Float
    ) -> [SceneGroup] {
        let vectors: [Vectors] = items.map { item in item.features.map { ($0.whole.unit, $0.person?.unit) } }
        var groups: [[Int]] = []
        for index in items.indices where !vectors[index].isEmpty {
            var best: (group: Int, distance: Float)?
            for (number, members) in groups.enumerated() {
                let total = members.reduce(Float(0)) { $0 + distance(vectors[index], vectors[$1]) }
                let average = total / Float(members.count)
                if average <= maximumDistance, average < best?.distance ?? .infinity { best = (number, average) }
            }
            if let best { groups[best.group].append(index) } else { groups.append([index]) }
        }
        return groups.map { SceneGroup(items: $0.map { items[$0].id }) }
    }

    /// 영상은 장면이 여럿이므로 가장 비슷한 장면끼리 비교한다.
    private static func distance(_ a: Vectors, _ b: Vectors) -> Float {
        var nearest = Float.infinity
        for first in a {
            for second in b {
                var value = distance(first.whole, second.whole)
                if let p = first.person, let q = second.person { value = (value + distance(p, q)) / 2 }
                nearest = min(nearest, value)
            }
        }
        return nearest
    }

    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard !a.isEmpty, a.count == b.count else { return .infinity }
        return a.withUnsafeBufferPointer { lhs in
            b.withUnsafeBufferPointer { rhs in
                var sum = SIMD8<Float>(repeating: 0)
                var i = 0
                let x = UnsafeRawPointer(lhs.baseAddress!)
                let y = UnsafeRawPointer(rhs.baseAddress!)
                while i + 8 <= lhs.count {
                    let offset = i * MemoryLayout<Float>.stride
                    let delta = x.loadUnaligned(fromByteOffset: offset, as: SIMD8<Float>.self)
                        - y.loadUnaligned(fromByteOffset: offset, as: SIMD8<Float>.self)
                    sum += delta * delta
                    i += 8
                }
                var total = sum.sum()
                while i < lhs.count {
                    let d = lhs[i] - rhs[i]
                    total += d * d
                    i += 1
                }
                return total.squareRoot()
            }
        }
    }
}

public enum GroupDating {
    /// 묶음 안에서 날짜를 아는 자료끼리 이 일수 안에서 모두 맞을 때만 나머지에 알려 준다.
    static let maximumSpan = 3

    /// 날짜를 모르는 자료에 같은 묶음의 날짜를 추정 근거로 더한다. 원래 근거가 있는 자료는 바꾸지 않는다.
    public static func spread(_ records: [TimingRecord], groups: [SceneGroup]) -> [TimingRecord] {
        var result = Dictionary(records.map { ($0.assetID, $0) }, uniquingKeysWith: { $1 })
        for group in groups {
            let ranges = group.items.compactMap { result[$0]?.range }.filter(\.isBounded)
            guard let first = ranges.map(\.low).min(), let last = ranges.map(\.high).max(), last - first <= maximumSpan,
                  let range = DayRange(earliest: Day(number: first), latest: Day(number: last))
            else { continue }
            for id in group.items {
                guard var record = result[id], record.range?.isBounded != true, !record.hasConflict else { continue }
                record.evidence.append(Evidence(kind: .visual, range: range, note: "비슷한 장면 \(ranges.count)개의 날짜"))
                // 그보다 먼저 올라온 자료라면 같은 날 찍은 것이 아니다.
                if !record.hasConflict { result[id] = record }
            }
        }
        return records.map { result[$0.assetID]! }
    }
}
