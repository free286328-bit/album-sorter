import Testing
@testable import AlbumCore

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 31)
    }
}

func ids(_ count: Int) -> [AssetID] { (0..<count).map { "asset-\($0)" } }

@Suite struct OrderPlannerTests {
    @Test func sameOrderNeedsNoMoves() throws {
        #expect(try OrderPlanner.moves(from: ids(600), to: ids(600)).isEmpty)
        #expect(try OrderPlanner.moves(from: [], to: []).isEmpty)
    }

    @Test func oneNewItemNeedsOneMove() throws {
        var target = ids(600)
        target.insert(target.removeLast(), at: 200)
        #expect(try OrderPlanner.moves(from: ids(600), to: target) == [Move(from: 599, to: 200)])
    }

    @Test func movingForwardUsesIndexAfterRemoval() throws {
        #expect(try OrderPlanner.moves(from: ["a", "b", "c", "d"], to: ["b", "c", "a", "d"]) == [Move(from: 0, to: 2)])
    }

    @Test func randomOrdersReachTarget() throws {
        var random = SeededGenerator(state: 7)
        for count in 0..<150 {
            let current = ids(count).shuffled(using: &random)
            let target = ids(count).shuffled(using: &random)
            let moves = try OrderPlanner.moves(from: current, to: target)
            #expect(OrderPlanner.applying(moves, to: current) == target)
            #expect(moves.count <= max(0, count - 1))
        }
    }

    @Test(arguments: [600, 5000]) func largeAlbums(count: Int) throws {
        var random = SeededGenerator(state: 11)
        let target = ids(count).shuffled(using: &random)
        let moves = try OrderPlanner.moves(from: ids(count), to: target)
        #expect(OrderPlanner.applying(moves, to: ids(count)) == target)
    }

    @Test func rejectsAnythingThatWouldAddOrDropItems() {
        #expect(throws: OrderError.membershipMismatch) { try OrderPlanner.moves(from: ["a", "b"], to: ["a"]) }
        #expect(throws: OrderError.membershipMismatch) { try OrderPlanner.moves(from: ["a", "b"], to: ["a", "c"]) }
        #expect(throws: OrderError.duplicateIDs) { try OrderPlanner.moves(from: ["a", "b"], to: ["a", "a"]) }
    }

    @Test func reconcileHandlesAddedAndRemovedItems() {
        let result = OrderPlanner.reconcile(saved: ["a", "b", "c", "d"], current: ["x", "d", "y", "c", "a"])
        #expect(result == ["x", "a", "c", "d", "y"])
    }
}
