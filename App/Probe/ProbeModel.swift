import AlbumCore
import Photos
import SwiftUI

@MainActor
final class ProbeModel: ObservableObject {
    struct AlbumRow: Identifiable {
        let id: String
        let title: String
    }

    @Published var albums: [AlbumRow] = []
    @Published var selected: AlbumState?
    @Published var assets: [PHAsset] = []
    @Published var message = ""
    @Published var isWorking = false
    @Published var divergedSnapshot: UUID?

    private let library = PhotoKitLibrary()
    private let store: FileOrderStore
    private let service: ReorderService

    init() {
        do {
            store = try FileOrderStore(directory: .applicationSupportDirectory.appending(path: "OrderBackups"))
        } catch {
            fatalError("백업 폴더를 만들 수 없습니다: \(error)")
        }
        service = ReorderService(library: library, store: store, isWritable: { TestAlbum.isWritable($0) })
    }

    var canWrite: Bool {
        guard let selected else { return false }
        return TestAlbum.isWritable(selected) && selected.canRearrange && divergedSnapshot == nil
    }

    func start() async {
        await run {
            guard await PHPhotoLibrary.requestAuthorization(for: .readWrite) == .authorized else {
                return "설정 > 개인정보 보호 > 사진에서 ‘전체 접근’을 허용해 주세요."
            }
            self.reloadAlbums()
            switch try await self.service.checkInterrupted() {
            case .none: return "앨범을 선택하세요."
            case .completed: return "지난번 작업은 정상적으로 끝나 있었습니다."
            case .notApplied: return "지난번 작업은 적용되지 않았고 순서는 그대로입니다."
            case .diverged(let id):
                let snapshot = try self.store.snapshot(id: id)
                let state = try await self.library.state(albumID: snapshot.albumID)
                if !TestAlbum.isWritable(state) {
                    try await self.load(snapshot.albumID)
                    return "이 앨범의 작업이 중단됐습니다. 촬영 시기 알아보기 → 전체 순서 미리보기에서 복원하세요."
                }
                self.divergedSnapshot = id
                return "지난번 작업이 중간에 끊겼습니다. 이전 순서로 복원할 수 있습니다."
            }
        }
    }

    func createTestAlbum() async {
        await run {
            let id = try await TestAlbum.create(count: 12)
            self.reloadAlbums()
            try await self.load(id)
            return "번호 그림 12장으로 테스트 앨범을 만들었습니다."
        }
    }

    func select(_ id: String) async {
        await run {
            try await self.load(id)
            return "순서를 읽었습니다."
        }
    }

    func reverse() async {
        await reorder { $0.reversed() }
    }

    func moveLastToThird() async {
        await reorder { order in
            guard order.count > 3 else { return order }
            var result = order
            result.insert(result.removeLast(), at: 2)
            return result
        }
    }

    func restoreOldest() async {
        await run {
            guard let id = self.selected?.id, let snapshot = try self.store.snapshots(albumID: id).last else {
                return "저장된 백업이 없습니다."
            }
            return try await self.restore(snapshot.id)
        }
    }

    func restoreInterrupted() async {
        await run {
            guard let id = self.divergedSnapshot else { return "" }
            try await self.service.acknowledgeInterrupted()
            self.divergedSnapshot = nil
            return try await self.restore(id)
        }
    }

    private func restore(_ snapshotID: UUID) async throws -> String {
        let albumID = try store.snapshot(id: snapshotID).albumID
        let result = try await service.restore(snapshotID: snapshotID)
        try await load(albumID)
        return result == .unchanged ? "이미 처음 순서입니다." : "처음 순서로 복원하고 다시 읽어 확인했습니다."
    }

    private func reorder(_ transform: @escaping ([AssetID]) -> [AssetID]) async {
        await run {
            guard let state = self.selected else { return "" }
            let result = try await self.service.apply(
                target: transform(state.order), basedOn: state.order, albumID: state.id
            )
            try await self.load(state.id)
            guard case .applied(_, let count, _) = result else { return "바꿀 것이 없습니다." }
            return "\(count)번 옮긴 뒤 다시 읽어 확인했습니다. 사진 앱에서도 같은 순서인지 보세요."
        }
    }

    private func load(_ id: String) async throws {
        selected = try await library.state(albumID: id)
        assets = try library.assets(albumID: id)
    }

    private func reloadAlbums() {
        albums = library.albums().map { AlbumRow(id: $0.localIdentifier, title: $0.localizedTitle ?? "이름 없음") }
    }

    private func run(_ work: @escaping () async throws -> String) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            message = try await work()
        } catch ReorderError.conflict {
            message = "그 사이 앨범이 바뀌어 적용하지 않았습니다. 앨범을 다시 선택하세요."
        } catch ReorderError.verificationFailed(let id) {
            divergedSnapshot = id
            message = "적용 결과가 예상과 다릅니다. 이전 순서로 복원하세요."
        } catch {
            message = "실패: \(error)"
        }
    }
}
