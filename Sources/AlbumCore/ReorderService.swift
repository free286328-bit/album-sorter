import Foundation

public struct AlbumState: Equatable, Sendable {
    public let id: String
    public let title: String
    public let canRearrange: Bool
    public let order: [AssetID]

    public init(id: String, title: String, canRearrange: Bool, order: [AssetID]) {
        self.id = id
        self.title = title
        self.canRearrange = canRearrange
        self.order = order
    }
}

/// 실제 사진 보관함과의 경계. 앱은 PhotoKit으로, 테스트는 메모리로 구현한다.
/// 자료를 삭제하거나 수정하는 기능은 의도적으로 두지 않는다.
public protocol AlbumLibrary: Sendable {
    func state(albumID: String) async throws -> AlbumState
    func cloudIDs(for order: [AssetID]) async -> [String?]
    /// 모든 이동을 하나의 변경으로 적용한다. 앨범이 `expected`와 다르면 적용하지 않고 오류를 던져야 한다.
    func apply(_ moves: [Move], albumID: String, expected: [AssetID]) async throws
}

public enum ReorderError: Error, Equatable {
    /// 쓰기가 허용되지 않은 앨범이다.
    case albumNotAllowed(title: String)
    case cannotRearrange
    /// 분석한 뒤 앨범이 바뀌었다. 다시 분석해야 한다.
    case conflict
    /// 적용은 끝났지만 다시 읽은 순서가 기대와 다르다. 백업으로 복원할 수 있다.
    case verificationFailed(snapshotID: UUID)
    /// 이전 작업이 중간에 끊겼고 아직 확인하지 않았다.
    case unresolvedPending
}

public enum ReorderResult: Equatable, Sendable {
    case unchanged
    /// `changeCount`는 사진 보관함에 변경을 요청한 횟수다. 1보다 크면 어긋난 항목을 다시 맞춘 것이다.
    case applied(snapshotID: UUID, moveCount: Int, changeCount: Int)
}

public enum InterruptedState: Equatable, Sendable {
    case none
    case completed
    case notApplied
    /// 목표와도 이전 순서와도 다르다. 사용자가 복원할지 정해야 한다.
    case diverged(snapshotID: UUID)
}

/// 확인 → 백업 → 적용 → 다시 읽어 검증하는 순서를 강제한다.
public actor ReorderService {
    /// PhotoKit은 여러 이동을 한 번에 요청하면 가끔 일부를 다른 자리에 둔다(docs/TEST_RESULTS.md).
    /// 처음 몇 번은 묶어서 요청하고, 그래도 남으면 하나씩 옮긴다.
    private static let batchedChanges = 3
    private static let maximumChanges = 60

    private let library: any AlbumLibrary
    private let store: any OrderStore
    private let isWritable: @Sendable (AlbumState) -> Bool

    public init(
        library: any AlbumLibrary,
        store: any OrderStore,
        isWritable: @escaping @Sendable (AlbumState) -> Bool
    ) {
        self.library = library
        self.store = store
        self.isWritable = isWritable
    }

    public func apply(target: [AssetID], basedOn expected: [AssetID], albumID: String) async throws -> ReorderResult {
        guard try store.pending() == nil else { throw ReorderError.unresolvedPending }
        let state = try await library.state(albumID: albumID)
        guard isWritable(state) else { throw ReorderError.albumNotAllowed(title: state.title) }
        guard state.canRearrange else { throw ReorderError.cannotRearrange }
        guard state.order == expected else { throw ReorderError.conflict }

        let moves = try OrderPlanner.moves(from: expected, to: target)
        guard !moves.isEmpty else { return .unchanged }

        let snapshot = OrderSnapshot(
            albumID: albumID,
            albumTitle: state.title,
            order: expected,
            cloudOrder: await library.cloudIDs(for: expected)
        )
        try store.save(snapshot)
        try store.savePending(
            PendingReorder(albumID: albumID, snapshotID: snapshot.id, before: expected, target: target)
        )

        let changeCount: Int
        do {
            changeCount = try await converge(from: expected, to: target, albumID: albumID, snapshotID: snapshot.id)
        } catch {
            // 바뀐 것이 없다고 확인될 때만 기록을 지운다. 확인하지 못하면 남겨 다음에 점검한다.
            if let after = try? await library.state(albumID: albumID), after.order == expected {
                try store.clearPending()
            }
            throw error
        }
        try store.clearPending()
        return .applied(snapshotID: snapshot.id, moveCount: moves.count, changeCount: changeCount)
    }

    /// 적용하고 다시 읽어 남은 차이만 또 옮긴다. 다시 읽은 순서가 목표와 같을 때만 성공이다.
    private func converge(
        from expected: [AssetID], to target: [AssetID], albumID: String, snapshotID: UUID
    ) async throws -> Int {
        let members = Set(target)
        var current = expected
        for change in 1...Self.maximumChanges {
            let remaining = try OrderPlanner.moves(from: current, to: target)
            let batch = change <= Self.batchedChanges ? remaining : Array(remaining.prefix(1))
            try await library.apply(batch, albumID: albumID, expected: current)
            current = try await library.state(albumID: albumID).order
            if current == target { return change }
            // 도중에 자료가 추가되거나 빠졌으면 더 건드리지 않는다.
            guard current.count == members.count, Set(current) == members else { break }
        }
        throw ReorderError.verificationFailed(snapshotID: snapshotID)
    }

    /// 복원도 일반 적용과 같은 절차를 거치므로 복원 직전 순서 역시 백업된다.
    public func restore(snapshotID: UUID) async throws -> ReorderResult {
        let snapshot = try store.snapshot(id: snapshotID)
        let current = try await library.state(albumID: snapshot.albumID).order
        let target = OrderPlanner.reconcile(saved: snapshot.order, current: current)
        return try await apply(target: target, basedOn: current, albumID: snapshot.albumID)
    }

    /// 앱을 시작할 때 호출한다. 결과가 분명하면 기록을 정리하고, 아니면 사용자에게 맡긴다.
    public func checkInterrupted() async throws -> InterruptedState {
        guard let pending = try store.pending() else { return .none }
        let current = try await library.state(albumID: pending.albumID).order
        if current == pending.target {
            try store.clearPending()
            return .completed
        }
        if current == pending.before {
            try store.clearPending()
            return .notApplied
        }
        return .diverged(snapshotID: pending.snapshotID)
    }

    /// `diverged` 상태에서 사용자가 현재 순서를 받아들이거나 복원하기로 정한 뒤 호출한다.
    public func acknowledgeInterrupted() throws {
        try store.clearPending()
    }
}
