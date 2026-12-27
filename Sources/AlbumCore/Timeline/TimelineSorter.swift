public struct Placement: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        case sameShoot
        case sameEvent
        case timing
    }

    public let assetID: AssetID
    /// 바로 앞에 오는 자료. nil이면 맨 앞이다.
    public let after: AssetID?
    public let reason: Reason
    /// 근거만으로는 구별되지 않는 자리의 수. 크면 검토를 권한다.
    public let equallyGoodSlots: Int
}

/// 이미 정렬된 자료가 잘못 놓인 것으로 보일 때의 제안. 사용자가 받아들이기 전에는 옮기지 않는다.
public struct Suggestion: Equatable, Sendable {
    public let assetID: AssetID
    public let conflictsWith: [AssetID]
}

public struct Proposal: Equatable, Sendable {
    public let order: [AssetID]
    public let placements: [Placement]
    public let suggestions: [Suggestion]
    /// 시기를 판단하지 못해 지금 자리에 그대로 둔 새 자료.
    public let onHold: [AssetID]
}

/// 자료를 촬영 시기에 맞는 자리에 놓은 순서를 제안한다. 앨범을 직접 바꾸지 않는다.
public struct TimelineSorter: Sendable {
    private let records: [AssetID: TimingRecord]
    private let precedences: [Precedence]
    /// 기간과 확신 단계는 근거에서 계산되는 값이라 자료마다 한 번만 계산해 둔다.
    private let resolved: [AssetID: (range: DayRange, confidence: Confidence)]

    public init(records: [TimingRecord], precedences: [Precedence] = []) {
        self.records = Dictionary(records.map { ($0.assetID, $0) }, uniquingKeysWith: { $1 })
        self.precedences = precedences
        resolved = self.records.compactMapValues { record in
            let confidence = record.confidence
            guard confidence != .onHold, let range = record.range else { return nil }
            return (range, confidence)
        }
    }

    /// 앨범 전체를 다시 정리한다. 처음 연결할 때 한 번 쓰고, 그 뒤에는 `propose`로 새 자료만 넣는다.
    /// - Parameter referenceCount: 앞에서부터 지금 순서를 참고할 자료의 수. 참고할 부분에서도 추정을 포함한
    ///   근거와 어긋나는 자료는 옮기고, 나머지 뒷부분은 지금 순서와 관계없이 근거만으로 놓는다.
    public func reorganize(order: [AssetID], referenceCount: Int) -> Proposal {
        let reference = Array(order.prefix(max(0, referenceCount)))
        let misplaced = suggestions(for: reference, includingEstimates: true).map(\.assetID)
        return propose(order: order, unsorted: Set(order.dropFirst(reference.count)), accepted: Set(misplaced))
    }

    /// 기존 순서를 뼈대로 두고 새 자료만 끼워 넣는다.
    /// - Parameters:
    ///   - unsorted: 아직 정렬하지 않은 새 자료
    ///   - accepted: 사용자가 옮기기로 받아들인 기존 자료
    public func propose(order: [AssetID], unsorted: Set<AssetID>, accepted: Set<AssetID> = []) -> Proposal {
        let candidates = order.filter { unsorted.contains($0) || accepted.contains($0) }
        let placeable = Set(candidates.filter(canPlace))
        var working = order.filter { !placeable.contains($0) }
        var placements: [Placement] = []

        // 날짜가 좁게 정해진 자료를 먼저 놓아 뒤에 놓을 자료의 기준으로 삼는다.
        let queue = candidates.filter(placeable.contains).enumerated().sorted {
            (width($0.element), $0.offset) < (width($1.element), $1.offset)
        }
        // 놓을 기준이 없는 자료는 기준이 생길 때까지 미룬다.
        var pending = queue.map(\.element)
        var isStuck = false
        while !pending.isEmpty {
            var postponed: [AssetID] = []
            for id in pending {
                if range(id) == nil, !isStuck, !hasAnchor(id, in: working) {
                    postponed.append(id)
                } else {
                    placements.append(insert(id, into: &working, unsorted: unsorted))
                }
            }
            isStuck = postponed.count == pending.count
            pending = postponed
        }

        return Proposal(
            order: working,
            placements: placements,
            suggestions: suggestions(for: order.filter { !unsorted.contains($0) && !accepted.contains($0) }),
            onHold: candidates.filter { !placeable.contains($0) }
        )
    }

    private func range(_ id: AssetID) -> DayRange? {
        resolved[id]?.range
    }

    private func width(_ id: AssetID) -> Int {
        range(id).map { $0.high - $0.low } ?? .max
    }

    private func canPlace(_ id: AssetID) -> Bool {
        range(id) != nil || records[id]?.shoot != nil || records[id]?.event != nil
            || precedences.contains { $0.earlier == id || $0.later == id }
    }

    private func hasAnchor(_ id: AssetID, in order: [AssetID]) -> Bool {
        let record = records[id]
        return order.contains { other in
            matches(record?.shoot, records[other]?.shoot) || matches(record?.event, records[other]?.event)
                || precedences.contains {
                    ($0.earlier == id && $0.later == other) || ($0.later == id && $0.earlier == other)
                }
        }
    }

    private func matches(_ a: String?, _ b: String?) -> Bool { a != nil && a == b }

    private func insert(_ id: AssetID, into order: inout [AssetID], unsorted: Set<AssetID>) -> Placement {
        // 판단을 보류해 끝에 남은 새 자료 뒤에는 놓지 않는다.
        var end = order.count
        while end > 0, unsorted.contains(order[end - 1]), !canPlace(order[end - 1]) { end -= 1 }

        let costs = slotCosts(id, order: order, end: end)
        let lowest = costs.min()!
        let slots = costs.indices.filter { costs[$0] == lowest }
        let (slot, reason) = choose(id, among: slots, order: order)
        order.insert(id, at: slot)
        return Placement(
            assetID: id,
            after: slot == 0 ? nil : order[slot - 1],
            reason: reason,
            equallyGoodSlots: reason == .timing ? slots.count : 1
        )
    }

    /// 자리마다 어기게 되는 선후 관계의 무게를 더한다. 사용자가 알려 준 관계가 가장 무겁다.
    private func slotCosts(_ id: AssetID, order: [AssetID], end: Int) -> [Int] {
        let own = range(id)
        var mustFollow: Set<AssetID> = []
        var mustPrecede: Set<AssetID> = []
        for precedence in precedences {
            if precedence.later == id { mustFollow.insert(precedence.earlier) }
            if precedence.earlier == id { mustPrecede.insert(precedence.later) }
        }
        var cost = 0
        var changes = [Int](repeating: 0, count: order.count)
        for (index, other) in order.enumerated() {
            var ifBefore = 0  // 다른 자료보다 앞에 놓일 때의 비용
            var ifAfter = 0
            if mustFollow.contains(other) { ifBefore += 100_000 }
            if mustPrecede.contains(other) { ifAfter += 100_000 }
            if let own, let (theirs, confidence) = resolved[other] {
                let weight = confidence == .estimated ? 1 : 4
                if theirs.isDefinitelyBefore(own) { ifBefore += weight }
                if own.isDefinitelyBefore(theirs) { ifAfter += weight }
            }
            cost += ifBefore
            changes[index] = ifAfter - ifBefore
        }
        var costs = [cost]
        for index in 0..<end {
            cost += changes[index]
            costs.append(cost)
        }
        return costs
    }

    /// 비용이 같은 자리 중에서 같은 촬영, 같은 행사, 가장 가까운 시기 순으로 이웃을 찾는다.
    private func choose(_ id: AssetID, among slots: [Int], order: [AssetID]) -> (Int, Placement.Reason) {
        let record = records[id]
        if let slot = slots.last(where: { $0 > 0 && matches(record?.shoot, records[order[$0 - 1]]?.shoot) }) {
            return (slot, .sameShoot)
        }
        if let slot = slots.last(where: { $0 > 0 && matches(record?.event, records[order[$0 - 1]]?.event) }) {
            return (slot, .sameEvent)
        }
        let whole = slots.filter { !splitsShoot(at: $0, order: order) }
        let usable = whole.isEmpty ? slots : whole
        guard let middle = range(id)?.middle else { return (usable.last!, .timing) }
        // 앞 자료의 시기가 가장 가까운 자리. 같으면 뒤쪽을 고른다.
        let best = usable.min { a, b in
            let (x, y) = (distance(middle, order: order, slot: a), distance(middle, order: order, slot: b))
            return x == y ? a > b : x < y
        }!
        return (best, .timing)
    }

    private func distance(_ middle: Int, order: [AssetID], slot: Int) -> Int {
        guard slot > 0, let other = range(order[slot - 1])?.middle else { return .max }
        return abs(middle - other)
    }

    private func splitsShoot(at slot: Int, order: [AssetID]) -> Bool {
        guard slot > 0, slot < order.count else { return false }
        return matches(records[order[slot - 1]]?.shoot, records[order[slot]]?.shoot)
    }

    /// 확실한 근거끼리 모순 없는 가장 무거운 묶음을 남기고, 거기서 빠진 자료를 후보로 제안한다.
    private func suggestions(for order: [AssetID], includingEstimates: Bool = false) -> [Suggestion] {
        let dated = order.compactMap { id -> (id: AssetID, range: DayRange, weight: Int)? in
            guard let (range, confidence) = resolved[id] else { return nil }
            switch confidence {
            case .confirmed: return (id, range, 1000)
            case .high: return (id, range, 100)
            case .estimated: return includingEstimates ? (id, range, 10) : nil
            case .onHold: return nil
            }
        }
        let keep = consistentSubset(dated.map { ($0.range, $0.weight) })
        return dated.indices.filter { !keep.contains($0) }.map { index in
            let item = dated[index]
            let conflicts = dated.indices.filter { other in
                keep.contains(other) && (other < index
                    ? item.range.isDefinitelyBefore(dated[other].range)
                    : dated[other].range.isDefinitelyBefore(item.range))
            }
            return Suggestion(assetID: item.id, conflictsWith: conflicts.map { dated[$0].id })
        }
    }

    /// 앞 자료들의 시작일 중 가장 늦은 날을 상태로 두는 동적 계획법.
    private func consistentSubset(_ items: [(range: DayRange, weight: Int)]) -> Set<Int> {
        let starts = Array(Set(items.map(\.range.low))).sorted()
        let position = Dictionary(uniqueKeysWithValues: starts.enumerated().map { ($1, $0) })
        var nodes: [(item: Int32, previous: Int32)] = []
        var best = [(weight: Int, node: Int32)](repeating: (-1, -1), count: starts.count + 1)
        best[0] = (0, -1)  // 0은 아직 아무것도 고르지 않은 상태, 나머지는 starts의 위치 + 1

        for (index, item) in items.enumerated() {
            let own = position[item.range.low]! + 1
            for state in stride(from: starts.count, to: own, by: -1)
            where best[state].weight >= 0 && starts[state - 1] <= item.range.high {
                nodes.append((Int32(index), best[state].node))
                best[state] = (best[state].weight + item.weight, Int32(nodes.count - 1))
            }
            let source = best[0...own].max { $0.weight < $1.weight }!
            nodes.append((Int32(index), source.node))
            best[own] = (source.weight + item.weight, Int32(nodes.count - 1))
        }
        var result: Set<Int> = []
        var cursor = best.max { $0.weight < $1.weight }!.node
        while cursor >= 0 {
            result.insert(Int(nodes[Int(cursor)].item))
            cursor = nodes[Int(cursor)].previous
        }
        return result
    }
}

/// 사용자가 정렬한 순서를 정답으로 삼아 제안의 정확도를 잰다.
public enum OrderEvaluation {
    /// `items`가 다른 자료와 이루는 쌍 중 선후가 정답과 같은 비율.
    /// `reference`에는 시기를 확인한 자료만 넣는다. 눈대중으로 정렬했거나 어지러운 부분은 정답이 아니다.
    public static func pairwiseAgreement(_ proposed: [AssetID], reference: [AssetID], items: Set<AssetID>) -> Double {
        let truth = Dictionary(uniqueKeysWithValues: reference.enumerated().map { ($1, $0) })
        let known = proposed.filter { truth[$0] != nil }
        var total = 0
        var right = 0
        for i in known.indices {
            for j in known.indices.dropFirst(i + 1) where items.contains(known[i]) || items.contains(known[j]) {
                total += 1
                if truth[known[i]]! < truth[known[j]]! { right += 1 }
            }
        }
        return total == 0 ? 1 : Double(right) / Double(total)
    }
}
