import AlbumCore
import Photos
import SwiftUI

/// 앨범 하나의 촬영 시기를 알아본다. 앨범을 바꾸는 기능은 없다.
@MainActor
final class AnalysisModel: ObservableObject {
    enum Grouping: Double, CaseIterable, Identifiable {
        case strict = 0.52
        case normal = 0.60
        case loose = 0.67
        var id: Double { rawValue }
        var k: Int { self == .strict ? 3 : self == .normal ? 6 : 10 }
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
    @Published var draft: [SceneDraft] = []
    @Published var groups: [GroupRow] = []
    @Published var records: [AssetID: TimingRecord] = [:]
    @Published var assets: [AssetID: PHAsset] = [:]
    @Published var reference: ReferenceBook?
    @Published var grouping = Grouping.normal {
        didSet { Task { await refresh() } }
    }

    let albumID: String
    @Published private(set) var order: [AssetID] = []
    @Published private(set) var proposed: [AssetID] = []
    @Published private(set) var computing = false
    @Published private(set) var suggestions: [AssetID: [AssetID]] = [:]
    private var index: ReviewIndex?
    private var versions: [AssetID: AssetVersion] = [:]
    private var indexedVersions: [AssetID: AssetVersion] = [:]
    private var worker: Task<ReviewResult, Never>?
    private struct ReviewResult: Sendable {
        let draft: [SceneDraft]
        let suggestions: [AssetID: [AssetID]]
        let index: ReviewIndex
        let versions: [AssetID: AssetVersion]
        let groups: [SceneGroup]
        let records: [AssetID: TimingRecord]
        let report: AnalysisReport
        let proposed: [AssetID]
    }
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
            order = []
            assets = [:]
            report = nil
            message = "기록을 열지 못했습니다: \(error)"
            return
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
    func save(_ range: DayRange?, note: String, for items: [AssetID]) async -> Bool {
        guard let store, progress == nil, !computing else { return false }
        message = ""
        do {
            try await store.saveReview(items.map { id in
                let evidence = range.map { [Evidence(kind: .user, range: $0, note: note)] } ?? []
                return TimingRecord(assetID: id, evidence: evidence)
            })
        } catch {
            message = "저장하지 못했습니다: \(error)"
            return false
        }
        await refresh()
        return true
    }

    private func reload() throws {
        let current = try PhotoKitLibrary().assets(albumID: albumID)
        versions = Dictionary(uniqueKeysWithValues: current.map { ($0.localIdentifier, LocalAnalyzer.assetToAnalyze($0).version) })
        order = current.map(\.localIdentifier)
        assets = Dictionary(current.map { ($0.localIdentifier, $0) }, uniquingKeysWith: { $1 })
    }

    private func refresh() async {
        guard let store else { return }
        refreshCount += 1
        let current = refreshCount
        computing = true
        worker?.cancel()
        let (order, reference, grouping, versions) = (order, reference, grouping, versions)
        let previous = index
        let cached = indexedVersions
        let work = Task.detached(priority: .userInitiated) { () -> ReviewResult in
            let entries = await store.analyses.filter {
                $0.value.method == AnalysisEntry.currentMethod && versions[$0.key] == $0.value.version
            }
            let done = order.compactMap { id in entries[id]?.result.map { (id: id, result: $0) } }
            let currentVersions = entries.filter { $0.value.result != nil }.mapValues(\.version)
            let graph: ReviewIndex
            if let previous, currentVersions == cached { graph = previous }
            else { graph = ReviewIndex(done.map { ($0.id, $0.result.features) }) }
            let raw = await store.timingRecords(for: order, today: .today, reference: reference)
            let records = raw.map { row in
                entries[row.assetID]?.result == nil ? TimingRecord(assetID: row.assetID) : row
            }
            let byID = Dictionary(uniqueKeysWithValues: records.map { ($0.assetID, $0) })
            let groups = graph.groups(limit: Float(grouping.rawValue), k: grouping.k, records: byID)
            let duplicates = DuplicateFinder.groups(done.map { ($0.id, $0.result.fingerprint) })
            let report = AnalysisReport(order: order, entries: entries, records: records, groups: groups,
                                        duplicates: duplicates, sortedDistances: graph.sample)
            return ReviewResult(draft: graph.draft(order: order, records: byID, book: reference, limit: Float(grouping.rawValue)), suggestions: graph.suggestions(byID), index: graph, versions: currentVersions, groups: groups, records: byID,
                                report: report, proposed: ReviewOrder.preview(order, records: byID))
        }
        worker = work
        let result = await work.value
        guard current == refreshCount else { return }
        computing = false
        worker = nil
        draft = result.draft
        suggestions = result.suggestions
        index = result.index
        indexedVersions = result.versions
        records = result.records
        report = result.report
        proposed = result.proposed
        groups = result.groups.map { group in
            GroupRow(group: group, datedCount: group.items.filter { records[$0]?.trustedRange != nil }.count)
        }.sorted {
            let a = $0.group.items.count - $0.datedCount
            let b = $1.group.items.count - $1.datedCount
            if a != b { return a > b }
            if $0.datedCount != $1.datedCount { return $0.datedCount > $1.datedCount }
            return $0.id < $1.id
        }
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
