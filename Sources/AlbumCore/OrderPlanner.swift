public typealias AssetID = String

/// PhotoKit `moveAssets(at:to:)` 한 번에 해당한다. `to`는 항목을 빼낸 뒤의 배열을 기준으로 한 위치다.
public struct Move: Equatable, Sendable {
    public let from: Int
    public let to: Int
    public init(from: Int, to: Int) {
        self.from = from
        self.to = to
    }
}

public enum OrderError: Error, Equatable {
    case duplicateIDs
    /// 두 순서의 구성원이 다르다. 순서 변경으로 항목이 추가되거나 빠지는 일을 막는다.
    case membershipMismatch
}

public enum OrderPlanner {
    /// 이미 올바른 상대 순서인 항목은 그대로 두고, 나머지만 옮기는 최소 이동 목록을 만든다.
    public static func moves(from current: [AssetID], to target: [AssetID]) throws -> [Move] {
        guard Set(current).count == current.count, Set(target).count == target.count else {
            throw OrderError.duplicateIDs
        }
        guard current.count == target.count, Set(current) == Set(target) else {
            throw OrderError.membershipMismatch
        }
        let rank = Dictionary(uniqueKeysWithValues: target.enumerated().map { ($1, $0) })
        var working = current.map { rank[$0]! }
        let fixed = longestIncreasingSubsequence(working)

        var moves: [Move] = []
        for item in 0..<target.count where !fixed.contains(item) {
            let from = working.firstIndex(of: item)!
            working.remove(at: from)
            let to = item == 0 ? 0 : working.firstIndex(of: item - 1)! + 1
            working.insert(item, at: to)
            if from != to { moves.append(Move(from: from, to: to)) }
        }
        return moves
    }

    public static func applying(_ moves: [Move], to order: [AssetID]) -> [AssetID] {
        var result = order
        for move in moves {
            let item = result.remove(at: move.from)
            result.insert(item, at: move.to)
        }
        return result
    }

    /// 백업 이후 앨범에 자료가 추가되거나 빠졌을 때 복원할 순서를 만든다.
    /// 사라진 자료는 건너뛰고, 새 자료는 지금 앨범에서 바로 앞에 있던 자료 뒤에 둔다.
    public static func reconcile(saved: [AssetID], current: [AssetID]) -> [AssetID] {
        let savedSet = Set(saved)
        let currentSet = Set(current)
        var leading: [AssetID] = []
        var following: [AssetID: [AssetID]] = [:]
        var anchor: AssetID?
        for id in current {
            if savedSet.contains(id) {
                anchor = id
            } else if let anchor {
                following[anchor, default: []].append(id)
            } else {
                leading.append(id)
            }
        }
        return leading + saved.filter(currentSet.contains).flatMap { [$0] + following[$0, default: []] }
    }

    private static func longestIncreasingSubsequence(_ values: [Int]) -> Set<Int> {
        var tails: [Int] = []
        var previous = [Int](repeating: -1, count: values.count)
        for (index, value) in values.enumerated() {
            var low = 0
            var high = tails.count
            while low < high {
                let mid = (low + high) / 2
                if values[tails[mid]] < value { low = mid + 1 } else { high = mid }
            }
            if low > 0 { previous[index] = tails[low - 1] }
            if low == tails.count { tails.append(index) } else { tails[low] = index }
        }
        var result: Set<Int> = []
        var cursor = tails.last ?? -1
        while cursor >= 0 {
            result.insert(values[cursor])
            cursor = previous[cursor]
        }
        return result
    }
}
