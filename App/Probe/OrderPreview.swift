import AlbumCore
import Photos
import SwiftUI

struct OrderPreview: View {
    @ObservedObject var model: AnalysisModel
    @State private var backups: [OrderSnapshot] = []
    @State private var restoreID: UUID?
    @State private var baseline: [AssetID] = []
    @State private var target: [AssetID] = []
    @State private var changed: [Int] = []
    @State private var onlyChanges = true
    @State private var busy = false
    @State private var approval = false
    @State private var notice = ""
    @State private var ready = false
    @State private var interrupted: UUID?
    @State private var prepared: UUID?
    @Environment(\.dismiss) private var dismiss

    private func store() throws -> FileOrderStore {
        try FileOrderStore(directory: URL.applicationSupportDirectory.appending(path: "OrderBackups"))
    }

    private func load() {
        do {
            let disk = try store()
            backups = try disk.snapshots(albumID: model.albumID)
            if let pending = try disk.pending() {
                guard pending.albumID == model.albumID else { throw ReorderError.unresolvedPending }
                interrupted = pending.snapshotID
                restoreID = pending.snapshotID
            }
            baseline = model.order
            rebuild()
        } catch { notice = "백업 상태를 확인할 수 없습니다. 시작 화면에서 중단된 작업을 확인하세요." }
    }

    private func rebuild() {
        prepared = nil
        ready = false
        if let restoreID {
            guard let snapshot = backups.first(where: { $0.id == restoreID }), snapshot.isIntact else {
                notice = "백업을 읽을 수 없습니다."
                return
            }
            target = OrderPlanner.reconcile(saved: snapshot.order, current: baseline)
        } else { target = model.proposed }
        guard baseline.count == target.count, Set(baseline) == Set(target), Set(target).count == target.count else {
            notice = "목록이 달라졌습니다. 다시 분석하세요."
            return
        }
        changed = target.indices.filter { target[$0] != baseline[$0] }
        ready = true
        notice = changed.isEmpty ? "현재 순서와 같습니다." : ""
    }

    private func validate() async throws -> AlbumState {
        let library = PhotoKitLibrary()
        let state = try await library.state(albumID: model.albumID)
        guard state.canRearrange, state.title == model.title, state.order == baseline, model.order == baseline,
              !model.computing, model.progress == nil,
              restoreID != nil || model.proposed == target,
              try library.isComplete(albumID: state.id, expected: baseline)
        else { throw ReorderError.conflict }
        return state
    }

    private func prepare() async {
        guard !busy, ready, !changed.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let state = try await validate()
            let disk = try store()
            let cloud = await PhotoKitLibrary().cloudIDs(for: baseline)
            let backup = OrderSnapshot(albumID: state.id, albumTitle: state.title, order: baseline, cloudOrder: cloud)
            try disk.save(backup)
            guard try disk.snapshot(id: backup.id) == backup else { throw StoreError.corrupted }
            prepared = backup.id
            approval = true
        } catch { notice = "백업 또는 앨범 검사 실패. 숨긴 항목과 앨범 변경 여부를 확인하세요. 적용하지 않았습니다." }
    }

    private func commit() async {
        guard !busy, ready, let prepared else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        busy = true
        defer { busy = false }
        do {
            let state = try await validate()
            let disk = try store()
            let snapshot = try disk.snapshot(id: prepared)
            guard snapshot.isIntact, snapshot.albumID == state.id, snapshot.order == baseline else { throw StoreError.corrupted }
            let service = ReorderService(library: PhotoKitLibrary(), store: disk, isWritable: { $0 == state })
            if let interrupted {
                guard restoreID == interrupted, let pending = try disk.pending(), pending.snapshotID == interrupted,
                      pending.albumID == state.id else { throw ReorderError.unresolvedPending }
                try await service.acknowledgeInterrupted()
            }
            _ = try await service.apply(target: target, basedOn: baseline, albumID: state.id)
            await model.open()
            model.message = "앨범을 다시 읽어 순서를 확인했습니다."
            dismiss()
        } catch {
            ready = false
            notice = "완료를 확인하지 못했습니다. 다시 적용하지 말고 시작 화면에서 상태와 백업을 확인하세요."
            await model.open()
        }
    }

    var body: some View {
        List {
            Section {
                if interrupted != nil {
                    Text("중단된 작업이 있습니다. 당시 백업으로 복원할 순서입니다.")
                } else {
                    Picker("작업", selection: $restoreID) {
                        Text("촬영 시기순 정리").tag(UUID?.none)
                        ForEach(backups, id: \.id) { backup in
                            Text("복원 · \(backup.createdAt.formatted(date: .numeric, time: .standard)) · \(backup.order.count)개").tag(Optional(backup.id))
                        }
                    }
                }
                Text("\(model.title) · 전체 \(baseline.count)개 · 위치 변경 \(changed.count)개")
                if restoreID == nil {
                    let held = model.records.values.filter { $0.trustedRange == nil }.count
                    Text("미확인 \(held)개는 현재 칸에 둡니다. 직접 입력과 원본 촬영 정보만 정렬에 씁니다.")
                }
                Toggle("바뀌는 위치만", isOn: $onlyChanges)
                if !notice.isEmpty { Text(notice).foregroundStyle(.secondary) }
            }
            Section("현재 → 변경 후") {
                ForEach(onlyChanges ? changed : Array(target.indices), id: \.self) { i in
                    if baseline.indices.contains(i) {
                        HStack {
                            Text("\(i+1)").monospacedDigit()
                            if let old = model.assets[baseline[i]] { Thumbnail(asset: old, side: 60) }
                            Image(systemName: "arrow.right")
                            if let new = model.assets[target[i]] { Thumbnail(asset: new, side: 60) }
                            Text(model.records[target[i]]?.trustedRange?.label ?? "보류").font(.caption)
                        }
                    }
                }
            }
            Section {
                Button("현재 순서 백업 후 승인하기") { Task { await prepare() } }
                    .disabled(!ready || changed.isEmpty)
            } footer: {
                Text("백업은 이 앱 안에 저장됩니다. 앱을 삭제하면 사라질 수 있습니다. 적용 중에는 사진 앱에서 앨범을 수정하지 마세요.")
            }
        }
        .navigationTitle("순서 미리보기")
        .disabled(busy)
        .navigationBarBackButtonHidden(busy)
        .overlay { if busy { ProgressView().padding().background(.regularMaterial) } }
        .onAppear { load() }
        .onChange(of: restoreID) { rebuild() }
        .alert("기존 앨범 순서를 변경할까요?", isPresented: $approval) {
            Button("취소", role: .cancel) { prepared = nil }
            Button("승인하고 적용") { Task { await commit() } }
        } message: {
            Text("‘\(model.title)’의 현재 순서를 백업했습니다. \(changed.count)개 위치가 바뀌며 iCloud에도 반영될 수 있습니다.")
        }
    }
}
