/// 크기나 압축이 달라도 비슷한 그림이면 비슷해지는 64비트 값(dHash).
public struct ImageHash: Hashable, Codable, Sendable {
    public static let width = 9
    public static let height = 8

    public let bits: UInt64
    /// 이웃한 점의 밝기 차이가 거의 없는 그림. 단색 화면끼리는 내용과 무관하게 같아 보이므로 비교하지 않는다.
    public let isFlat: Bool

    /// - Parameter gray: 가로 9, 세로 8로 줄인 밝기 값을 왼쪽 위부터 나열한 것
    public init?(gray: [UInt8]) {
        guard gray.count == Self.width * Self.height else { return nil }
        var bits: UInt64 = 0
        var contrast = 0
        for row in 0..<Self.height {
            for column in 0..<(Self.width - 1) {
                let left = gray[row * Self.width + column]
                let right = gray[row * Self.width + column + 1]
                bits = bits << 1 | (left > right ? 1 : 0)
                contrast += abs(Int(left) - Int(right))
            }
        }
        self.bits = bits
        isFlat = contrast < 64 * 2
    }

    public func distance(to other: ImageHash) -> Int {
        (bits ^ other.bits).nonzeroBitCount
    }
}

/// 중복 비교에 필요한 정보. 사진은 해시 하나, 영상은 대표 장면마다 하나를 가진다.
public struct VisualFingerprint: Hashable, Codable, Sendable {
    public let hashes: [ImageHash]
    public let pixelWidth: Int
    public let pixelHeight: Int
    /// 초 단위 길이. 사진은 0이다.
    public let duration: Double

    public init(hashes: [ImageHash], pixelWidth: Int, pixelHeight: Int, duration: Double) {
        self.hashes = hashes
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.duration = duration
    }
}

/// 같은 것으로 보이는 자료 묶음. 알려 주기만 하며 삭제하지 않는다.
public struct DuplicateGroup: Equatable, Sendable {
    public let items: [AssetID]
}

public enum DuplicateFinder {
    /// 재인코딩이나 크기 변경 정도의 차이. 연속 촬영한 다른 사진까지 묶이지 않도록 좁게 둔다.
    static let maximumDistance = 4

    public static func groups(_ items: [(id: AssetID, fingerprint: VisualFingerprint)]) -> [DuplicateGroup] {
        var parent = Array(items.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while parent[index] != index {
                parent[index] = parent[parent[index]]
                index = parent[index]
            }
            return index
        }
        // 길이순으로 늘어놓고 길이가 비슷한 자료끼리만 비교한다.
        let sorted = items.indices.sorted { items[$0].fingerprint.duration < items[$1].fingerprint.duration }
        for (position, a) in sorted.enumerated() {
            let first = items[a].fingerprint
            for b in sorted[(position + 1)...] {
                let second = items[b].fingerprint
                if second.duration - first.duration > 0.5 { break }
                if isSame(first, second) { parent[root(a)] = root(b) }
            }
        }
        return Dictionary(grouping: items.indices, by: root).values
            .filter { $0.count > 1 }
            .sorted { $0[0] < $1[0] }
            .map { DuplicateGroup(items: $0.map { items[$0].id }) }
    }

    static func isSame(_ a: VisualFingerprint, _ b: VisualFingerprint) -> Bool {
        guard (a.duration == 0) == (b.duration == 0), a.hashes.count == b.hashes.count else { return false }
        // 잘라낸 사본은 원본과 구성이 다르므로 가로세로 비율이 다르면 묶지 않는다.
        let ratio = Double(a.pixelWidth * b.pixelHeight) / Double(max(1, a.pixelHeight * b.pixelWidth))
        guard (0.97...1.03).contains(ratio) else { return false }
        let pairs = zip(a.hashes, b.hashes).filter { !$0.isFlat && !$1.isFlat }
        return !pairs.isEmpty && pairs.allSatisfy { $0.distance(to: $1) <= maximumDistance }
    }
}
