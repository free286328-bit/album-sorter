import AlbumCore
import Photos
import SwiftUI

/// 앨범 하나의 촬영 시기를 알아본다. 앨범을 바꾸는 기능은 없다.
@MainActor
final class AnalysisModel: ObservableObject {
    /// 앨범의 모든 쌍 중 비슷하다고 볼 비율.
    enum Grouping: Double, CaseIterable, Identifiable {
        case strict = 0.005
        case normal = 0.015
        case loose = 0.04

        /// 공개 예시로 잰 값이다. 같은 영상의 장면끼리는 절반이 0.55 아래, 다른 영상과 사진은 95%가 0.9 위였다.
        var ceiling: Float {
            switch self {
            case .strict: 0.45
            case .normal: 0.6
            case .loose: 0.75
            }
        }

        var id: Double { rawValue }
        var title: String {
            switch self {
            case .strict: "엄격하게"
            case .normal: "보통"
            case .loose: "느슨하게"
            }
        }
    }

    struct GroupRow: Identifiable {
        let group: SceneGroup
        /// 묶음 안에서 시기를 아는 자료의 수.
        let datedCount: Int
        var id: AssetID { group.items[0] }
    }

    let title: String
    @Published var progress: (finished: Int, total: Int)?
    @Published var message = ""
    @Published var report: AnalysisReport?
    @Published var groups: [GroupRow] = []
    @Published var records: [AssetID: TimingRecord] = [:]
    @Published var assets: [AssetID: PHAsset] = [:]
    @Published var reference: ReferenceBook?
    @Published var grouping = Grouping.normal {
        didSet { Task { await refresh() } }
    }

    private let albumID: String
    private var order: [AssetID] = []
    private var store: AnalysisStore?
    private var task: Task<Void, Never>?
    private var refreshCount = 0
    private static let folder = URL.applicationSupportDirectory
    /// 같은 파일을 두 곳에서 쓰면 기록이 깨지므로 앱 전체에서 하나만 연다.
    private static let sharedStore = Result { try AnalysisStore(url: folder.appending(path: "analysis.jsonl")) }
    private static var models: [String: AnalysisModel] = [:]
    private static let referenceFile = folder.appending(path: "reference.json")

    /// 화면을 나갔다 와도 진행 중이던 분석을 이어서 보여 준다.
    static func shared(albumID: String, title: String) -> AnalysisModel {
        if let model = models[albumID] { return model }
        let model = AnalysisModel(albumID: albumID, title: title)
        models[albumID] = model
        return model
    }

    private init(albumID: String, title: String) {
        self.albumID = albumID
        self.title = title
    }

    func open() async {
        guard task == nil else { return }
        do {
            store = try Self.sharedStore.get()
            try reload()
        } catch {
            message = "기록을 열지 못했습니다: \(error)"
        }
        if let data = try? Data(contentsOf: Self.referenceFile) { reference = try? ReferenceBook(data) }
        await refresh()
    }

    func start() {
        guard task == nil, let store else { return }
        message = ""
        task = Task {
            UIApplication.shared.isIdleTimerDisabled = true
            do {
                try reload()
                let pending = order.compactMap { assets[$0] }.map(LocalAnalyzer.assetToAnalyze)
                progress = (0, pending.count)
                let summary = try await AnalysisQueue(store: store, analyzer: LocalAnalyzer())
                    .run(pending, retryFailed: true) { finished, total in
                        Task { @MainActor in self.progress = (finished, total) }
                    }
                message = summary.stopped.map { "멈춤: \($0). 다시 누르면 이어서 합니다." } ?? "분석을 마쳤습니다."
            } catch {
                message = "분석하지 못했습니다: \(error)"
            }
            UIApplication.shared.isIdleTimerDisabled = false
            await refresh()
            progress = nil
            task = nil
        }
    }

    func stop() { task?.cancel() }

    func importReference(_ result: Result<URL, Error>) async {
        do {
            let url = try result.get()
            let opened = url.startAccessingSecurityScopedResource()
            defer { if opened { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            let book = try ReferenceBook(data)
            try data.write(to: Self.referenceFile, options: .atomic)
            reference = book
            message = "활동 시기 \(book.entries.count)개를 불러왔습니다."
        } catch {
            message = "활동 시기 파일을 읽지 못했습니다."
        }
        await refresh()
    }

    /// 사용자가 알려 준 시기를 저장한다. nil이면 알려 준 시기를 지운다.
    func save(_ range: DayRange?, note: String, for items: [AssetID]) async {
        guard let store else { return }
        do {
            let shoot = range?.isSingleDay == true && items.count > 1 ? UUID().uuidString : nil
            for id in items {
                let evidence = range.map { [Evidence(kind: .user, range: $0, note: note)] } ?? []
                try await store.save(user: TimingRecord(assetID: id, evidence: evidence, shoot: shoot))
            }
            message = ""
        } catch {
            message = "저장하지 못했습니다: \(error)"
        }
        await refresh()
    }

    private func reload() throws {
        let current = try PhotoKitLibrary().assets(albumID: albumID)
        order = current.map(\.localIdentifier)
        assets = Dictionary(current.map { ($0.localIdentifier, $0) }, uniquingKeysWith: { $1 })
    }

    private func refresh() async {
        guard let store else { return }
        refreshCount += 1
        let current = refreshCount
        let (order, reference, grouping) = (order, reference, grouping)
        let result = await Task.detached(priority: .userInitiated) {
            let entries = await store.analyses
            let done = order.compactMap { id in entries[id]?.result.map { (id: id, result: $0) } }
            let distances = SceneGrouper.sortedDistances(done.map(\.result.features))
            let groups = SceneGrouper.groups(
                done.map { ($0.id, $0.result.features) },
                maximumDistance: SceneGrouper.limit(distances, fraction: grouping.rawValue, ceiling: grouping.ceiling)
            )
            let duplicates = DuplicateFinder.groups(done.map { ($0.id, $0.result.fingerprint) })
            let records = GroupDating.spread(
                await store.timingRecords(for: order, today: .today, reference: reference), groups: groups
            )
            let report = AnalysisReport(
                order: order, entries: entries, records: records, groups: groups, duplicates: duplicates,
                sortedDistances: distances
            )
            return (groups, records, report)
        }.value
        // 기다리는 동안 다시 계산하기 시작했으면 옛 결과는 버린다.
        guard current == refreshCount else { return }
        records = Dictionary(result.1.map { ($0.assetID, $0) }, uniquingKeysWith: { $1 })
        report = result.2
        groups = result.0.map { group in
            GroupRow(group: group, datedCount: group.items.filter { records[$0]?.confidence != .onHold }.count)
        }.sorted { $0.group.items.count > $1.group.items.count }
    }
}

extension Day {
    static var today: Day { Day(Date()) }

    init(_ date: Date) {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        self = Day(parts.year!, parts.month!, parts.day!)!
    }
}

extension DayRange {
    var label: String {
        switch (earliest, latest) {
        case let (first?, last?): first == last ? "\(first)" : "\(first) ~ \(last)"
        case let (nil, last?): "\(last) 이전"
        case let (first?, nil): "\(first) 이후"
        case (nil, nil): "모름"
        }
    }
}
