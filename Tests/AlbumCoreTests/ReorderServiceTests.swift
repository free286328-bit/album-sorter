import Foundation
import Testing
@testable import AlbumCore

struct Offline: Error {}

actor FakeLibrary: AlbumLibrary {
    enum Fault { case none, failBeforeApply, stuckAfterFirstMove, misplacesOne, itemAddedDuringApply, crashAfterApply, unreadableAfterFailure }

    var order: [AssetID]
    var title = "앨범정리 테스트"
    var canRearrange = true
    var fault = Fault.none
    private(set) var applyCount = 0
    private var unreadable = false

    init(_ order: [AssetID]) { self.order = order }

    func set(order: [AssetID]) { self.order = order }
    func set(fault: Fault) { self.fault = fault; unreadable = false }
    func set(title: String) { self.title = title }
    func set(canRearrange: Bool) { self.canRearrange = canRearrange }

    func state(albumID: String) throws -> AlbumState {
        if unreadable { throw Offline() }
        return AlbumState(id: albumID, title: title, canRearrange: canRearrange, order: order)
    }

    func cloudIDs(for order: [AssetID]) -> [String?] { order.map { "cloud-" + $0 } }

    func apply(_ moves: [Move], albumID: String, expected: [AssetID]) throws {
        applyCount += 1
        switch fault {
        case .none: order = OrderPlanner.applying(moves, to: order)
        case .failBeforeApply: throw Offline()
        case .stuckAfterFirstMove:
            if applyCount == 1 { order = OrderPlanner.applying(Array(moves.prefix(1)), to: order) }
        case .misplacesOne:
            // 실제 PhotoKit에서 관찰된 동작: 여러 이동을 묶으면 한 항목이 다른 자리에 놓인다.
            order = OrderPlanner.applying(moves, to: order)
            if moves.count > 1 { order.insert(order.remove(at: 1), at: 9) }
        case .itemAddedDuringApply:
            order = OrderPlanner.applying(moves, to: order)
            order.insert("new", at: 3)
        case .crashAfterApply:
            order = OrderPlanner.applying(moves, to: order)
            throw Offline()
        case .unreadableAfterFailure:
            unreadable = true
            throw Offline()
        }
    }
}

struct FailingStore: OrderStore {
    func save(_ snapshot: OrderSnapshot) throws { throw Offline() }
    func snapshot(id: UUID) throws -> OrderSnapshot { throw StoreError.notFound }
    func snapshots(albumID: String) throws -> [OrderSnapshot] { [] }
    func savePending(_ pending: PendingReorder) throws {}
    func pending() throws -> PendingReorder? { nil }
    func clearPending() throws {}
}

@Suite struct ReorderServiceTests {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let original = ids(20)
    let target = Array(ids(20).reversed())

    func make() throws -> (FakeLibrary, FileOrderStore, ReorderService) {
        let library = FakeLibrary(original)
        let store = try FileOrderStore(directory: directory)
        return (library, store, service(library, store))
    }

    func service(_ library: FakeLibrary, _ store: any OrderStore) -> ReorderService {
        ReorderService(library: library, store: store) { $0.title.hasPrefix("앨범정리 테스트") }
    }

    func snapshotID(_ result: ReorderResult) throws -> UUID {
        guard case .applied(let id, _, _) = result else { throw Offline() }
        return id
    }

    @Test func applyThenRestoreReturnsOriginalOrder() async throws {
        let (library, store, service) = try make()
        let id = try snapshotID(await service.apply(target: target, basedOn: original, albumID: "A"))
        #expect(await library.order == target)
        #expect(try store.snapshot(id: id).order == original)
        #expect(try store.snapshot(id: id).cloudOrder.first == "cloud-asset-0")
        _ = try await service.restore(snapshotID: id)
        #expect(await library.order == original)
        #expect(try store.snapshots(albumID: "A").count == 2)
        #expect(try store.pending() == nil)
    }

    @Test func refusesAlbumsThatAreNotAllowed() async throws {
        let (library, store, service) = try make()
        await library.set(title: "다른 앨범")
        await #expect(throws: ReorderError.albumNotAllowed(title: "다른 앨범")) {
            try await service.apply(target: target, basedOn: original, albumID: "A")
        }
        #expect(await library.applyCount == 0)
        #expect(try store.snapshots(albumID: "A").isEmpty)
    }

    @Test func refusesAlbumThatCannotBeRearranged() async throws {
        let (library, _, service) = try make()
        await library.set(canRearrange: false)
        await #expect(throws: ReorderError.cannotRearrange) {
            try await service.apply(target: target, basedOn: original, albumID: "A")
        }
    }

    @Test func refusesStaleAnalysis() async throws {
        let (library, _, service) = try make()
        await library.set(order: original + ["new"])
        await #expect(throws: ReorderError.conflict) {
            try await service.apply(target: target, basedOn: original, albumID: "A")
        }
        #expect(await library.applyCount == 0)
    }

    @Test func doesNotTouchAlbumWhenBackupFails() async throws {
        let library = FakeLibrary(original)
        await #expect(throws: Offline.self) {
            try await service(library, FailingStore()).apply(target: target, basedOn: original, albumID: "A")
        }
        #expect(await library.applyCount == 0)
    }

    @Test func cleanFailureLeavesAlbumAndAllowsRetry() async throws {
        let (library, _, service) = try make()
        await library.set(fault: .failBeforeApply)
        await #expect(throws: Offline.self) {
            try await service.apply(target: target, basedOn: original, albumID: "A")
        }
        #expect(await library.order == original)
        await library.set(fault: .none)
        _ = try await service.apply(target: target, basedOn: original, albumID: "A")
        #expect(await library.order == target)
    }

    @Test func stuckApplyIsDetectedAndRecoverable() async throws {
        let (library, store, service) = try make()
        await library.set(fault: .stuckAfterFirstMove)
        await #expect(throws: ReorderError.self) {
            try await service.apply(target: target, basedOn: original, albumID: "A")
        }
        let pending = try #require(try store.pending())
        #expect(try await service.checkInterrupted() == .diverged(snapshotID: pending.snapshotID))
        await library.set(fault: .none)
        await #expect(throws: ReorderError.unresolvedPending) {
            try await service.restore(snapshotID: pending.snapshotID)
        }
        try await service.acknowledgeInterrupted()
        _ = try await service.restore(snapshotID: pending.snapshotID)
        #expect(await library.order == original)
    }

    @Test func correctsItemsThatPhotoKitMisplaces() async throws {
        let (library, store, service) = try make()
        await library.set(fault: .misplacesOne)
        let result = try await service.apply(target: target, basedOn: original, albumID: "A")
        #expect(await library.order == target)
        guard case .applied(_, _, let changes) = result else { throw Offline() }
        #expect(changes == 2)
        #expect(try store.pending() == nil)
    }

    @Test func stopsWhenItemsAreAddedDuringApply() async throws {
        let (library, store, service) = try make()
        await library.set(fault: .itemAddedDuringApply)
        await #expect(throws: ReorderError.self) {
            try await service.apply(target: target, basedOn: original, albumID: "A")
        }
        #expect(await library.applyCount == 1)
        #expect(try store.pending() != nil)
    }

    @Test func recognisesCompletedWorkAfterRestart() async throws {
        let (library, store, service) = try make()
        await library.set(fault: .crashAfterApply)
        await #expect(throws: Offline.self) {
            try await service.apply(target: target, basedOn: original, albumID: "A")
        }
        let restarted = self.service(library, store)
        #expect(try await restarted.checkInterrupted() == .completed)
        #expect(try await restarted.checkInterrupted() == .none)
    }

    @Test func recognisesUnappliedWorkAfterRestart() async throws {
        let (library, store, service) = try make()
        await library.set(fault: .unreadableAfterFailure)
        await #expect(throws: Offline.self) {
            try await service.apply(target: target, basedOn: original, albumID: "A")
        }
        await library.set(fault: .none)
        #expect(try await self.service(library, store).checkInterrupted() == .notApplied)
    }

    @Test func restoreSurvivesAddedAndDeletedItems() async throws {
        let (library, _, service) = try make()
        let id = try snapshotID(await service.apply(target: target, basedOn: original, albumID: "A"))
        await library.set(order: target.filter { $0 != "asset-5" } + ["new"])
        _ = try await service.restore(snapshotID: id)
        #expect(await library.order == ["asset-0", "new"] + original.dropFirst().filter { $0 != "asset-5" })
    }

    @Test func corruptedBackupIsRejectedButOthersStayUsable() async throws {
        let (_, store, _) = try make()
        let good = OrderSnapshot(albumID: "A", albumTitle: "t", order: original, cloudOrder: [])
        let bad = OrderSnapshot(albumID: "A", albumTitle: "t", order: original, cloudOrder: [])
        try store.save(good)
        try store.save(bad)
        let file = directory.appendingPathComponent("order-\(bad.id.uuidString).json")
        let text = try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "asset-3", with: "asset-X")
        try text.write(to: file, atomically: true, encoding: .utf8)
        #expect(throws: StoreError.corrupted) { try store.snapshot(id: bad.id) }
        #expect(try store.snapshots(albumID: "A") == [good])
    }
}
