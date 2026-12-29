import Foundation

/// A visual match is an invitation to review. It is never a date.
public struct ReviewIndex: Sendable {
    private struct Link: Sendable {
        let id: Int
        let score: Float
    }
    private let ids: [AssetID]
    private let neighbors: [[Link]]
    public let sample: [Float]
    private typealias Frame = (image: [Float], subject: [Float]?)

    public init(_ input: [(id: AssetID, features: [SceneFeature])]) {
        let rows = input.sorted { $0.id < $1.id }
        ids = rows.map(\.id)
        let vectors: [[Frame]] = rows.map { row in
            row.features.map { ($0.whole.unit, $0.person?.unit) }
        }
        var lists = [[Link]](repeating: [], count: rows.count)
        var distances: [Float] = []
        let step = max(1, (rows.count + 599) / 600)
        func offer(_ i: Int, _ j: Int, _ d: Float) {
            if lists[i].count == 12, let last = lists[i].last, last.score <= d { return }
            let slot = lists[i].firstIndex { $0.score > d } ?? lists[i].count
            lists[i].insert(Link(id: j, score: d), at: slot)
            if lists[i].count > 12 { lists[i].removeLast() }
        }
        for i in rows.indices {
            if Task.isCancelled { break }
            for j in (i + 1)..<rows.count {
                let d = Self.compare(vectors[i], vectors[j])
                guard d.isFinite else { continue }
                if i % step == 0 && j % step == 0 { distances.append(d) }
                if d <= 0.80 { offer(i, j, d); offer(j, i, d) }
            }
        }
        neighbors = lists
        sample = distances.sorted()
    }

    // Require support from two distinct frames on both sides for video pairs.
    private static func compare(_ a: [Frame], _ b: [Frame]) -> Float {
        var first = Float.infinity, next = Float.infinity
        var x = -1, y = -1
        for i in a.indices {
            for j in b.indices {
                var d = SceneGrouper.distance(a[i].image, b[j].image)
                if let p = a[i].subject, let q = b[j].subject {
                    d = 0.45 * d + 0.55 * SceneGrouper.distance(p, q)
                }
                if d < first { first = d; x = i; y = j }
            }
        }
        guard a.count > 1, b.count > 1 else { return first }
        for i in a.indices where i != x {
            for j in b.indices where j != y {
                var d = SceneGrouper.distance(a[i].image, b[j].image)
                if let p = a[i].subject, let q = b[j].subject {
                    d = 0.45 * d + 0.55 * SceneGrouper.distance(p, q)
                }
                next = min(next, d)
            }
        }
        return 0.65 * first + 0.35 * next
    }

    /// Direct neighbors only. Never use guessed dates as seeds.
    public func suggestions(_ records: [AssetID: TimingRecord]) -> [AssetID: [AssetID]] {
        var result: [AssetID: [AssetID]] = [:]
        for i in ids.indices where records[ids[i]]?.trustedRange == nil {
            let upper = records[ids[i]]?.postingHint
            let matches = neighbors[i].compactMap { link -> AssetID? in
                guard link.score <= 0.70, neighbors[link.id].contains(where: { $0.id == i }),
                      let r = records[ids[link.id]]?.trustedRange,
                      let start = r.earliest else { return nil }
                if let upper, start > upper { return nil }
                return ids[link.id]
            }
            if !matches.isEmpty { result[ids[i]] = Array(matches.prefix(3)) }
        }
        return result
    }

    public func groups(limit: Float, k: Int, records: [AssetID: TimingRecord]) -> [SceneGroup] {
        let links = neighbors.map { row in
            Dictionary(uniqueKeysWithValues: row.prefix(max(0,k)).filter { $0.score <= limit }.map { ($0.id, $0.score) })
        }
        var edges: [(a: Int, b: Int, d: Float)] = []
        for i in ids.indices {
            for (j, d) in links[i] where i < j && links[j][i] != nil {
                edges.append((i,j,d))
            }
        }
        edges.sort { ($0.d, $0.a, $0.b) < ($1.d, $1.a, $1.b) }
        var root = Array(ids.indices)
        var members = ids.indices.map { [$0] }
        for edge in edges {
            let a = root[edge.a], b = root[edge.b]
            guard a != b, members[a].allSatisfy({ i in
                members[b].allSatisfy { j in
                    guard links[i][j] != nil, links[j][i] != nil else { return false }
                    if let x = records[ids[i]]?.trustedRange, let y = records[ids[j]]?.trustedRange {
                        return x.intersection(y) != nil
                    }
                    return true
                }
            }) else { continue }
            for i in members[b] { root[i] = a }
            members[a] += members[b]
            members[b] = []
        }
        return members.filter { !$0.isEmpty }.map { group in
            func cost(_ i: Int) -> Float { group.reduce(0) { $0 + (links[i][$1] ?? 0) } }
            let sorted = group.sorted { (cost($0), $0) < (cost($1), $1) }
            return SceneGroup(items: sorted.map { ids[$0] })
        }
    }
}

public extension TimingRecord {
    var postingHint: Day? {
        evidence.filter { $0.kind == .posted }.compactMap(\.range.latest).min()
    }
    // Keep manual observations separate from machine hypotheses.
    var trustedRange: DayRange? {
        let reliable = evidence.filter { $0.kind == .user || $0.kind == .originalCapture }
        guard let first = reliable.first else { return nil }
        let result = reliable.dropFirst().reduce(Optional(first.range)) { $0?.intersection($1.range) }
        guard let result, result.isBounded else { return nil }
        if let latest = postingHint, let start = result.earliest, start > latest { return nil }
        return result
    }
}

public enum ReviewOrder {
    /// Keep unknown slots fixed. Stable topological order for overlapping intervals.
    public static func preview(_ order: [AssetID], records: [AssetID: TimingRecord]) -> [AssetID] {
        var pending = order.indices.compactMap { i -> (Int, DayRange)? in
            guard let range = records[order[i]]?.trustedRange else { return nil }
            return (i, range)
        }
        let slots = pending.map { $0.0 }
        var result = order
        for slot in slots {
            let end = pending.reduce(Int.max) { min($0, $1.1.high) }
            guard let i = pending.firstIndex(where: { $0.1.low <= end }) else { return order }
            result[slot] = order[pending.remove(at: i).0]
        }
        return result
    }
}


public struct SceneDraft: Identifiable, Sendable {
    public let id: AssetID
    public let items: [AssetID]
    public let period: DayRange?
    public let posted: Day?
    public let candidates: [ReferenceBook.Entry]
    public let verified: Bool
}

public extension ReviewIndex {
    /// Read-only review cards. Never persist a neighbor's clue or treat upload time as capture.
    func draft(order: [AssetID], records: [AssetID: TimingRecord], book: ReferenceBook?,
               limit: Float) -> [SceneDraft] {
        let positions = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        func clue(_ id: AssetID) -> DayRange? {
            guard let row = records[id] else { return nil }
            if let trusted = row.trustedRange { return trusted }
            guard !row.hasConflict, !row.evidence.contains(where: { $0.kind == .user || $0.kind == .originalCapture }) else { return nil }
            let hints = row.evidence.filter { [.event, .fileName, .onScreenText].contains($0.kind) }
            guard let initial = hints.first?.range else { return nil }
            let joined = hints.dropFirst().reduce(Optional(initial)) { $0?.intersection($1.range) }
            guard let joined, joined.isBounded else { return nil }
            if let cap = row.postingHint, joined.low > cap.number { return nil }
            return joined
        }
        let ranges = Dictionary(uniqueKeysWithValues: order.compactMap { id in clue(id).map { (id, $0) } })
        func lane(_ id: AssetID) -> Int {
            ranges[id] != nil ? 0 : records[id]?.postingHint != nil ? 1 : 2
        }
        func key(_ id: AssetID) -> Int {
            ranges[id]?.low ?? records[id]?.postingHint?.number ?? Int.max
        }
        let sorted = order.sorted { (lane($0), key($0)) < (lane($1), key($1)) }
        var unused = Set(order)
        var cards: [SceneDraft] = []
        for id in sorted where unused.remove(id) != nil {
            let period = ranges[id]
            let posted = records[id]?.postingHint
            var items = [id]
            if let i = positions[id], records[id]?.hasConflict != true {
                for link in neighbors[i] where link.score <= limit {
                    let other = ids[link.id]
                    guard unused.contains(other), ranges[other] == nil,
                          records[other]?.hasConflict != true,
                          records[other]?.postingHint == nil || (period != nil && (period?.low ?? Int.max) <= (records[other]?.postingHint?.number ?? Int.max)),
                          neighbors[link.id].contains(where: { $0.id == i }) else { continue }
                    items.append(other)
                    unused.remove(other)
                }
            }
            var matches: [ReferenceBook.Entry] = []
            if let period, let book {
                matches = book.entries(startingBy: posted).filter {
                    $0.range.intersection(period) != nil
                }.sorted {
                    ($0.range.high - $0.range.low, $0.id) < ($1.range.high - $1.range.low, $1.id)
                }
            }
            cards.append(SceneDraft(id: id, items: items, period: period, posted: posted,
                                    candidates: Array(matches.prefix(3)), verified: records[id]?.trustedRange != nil))
        }
        return cards
    }
}
