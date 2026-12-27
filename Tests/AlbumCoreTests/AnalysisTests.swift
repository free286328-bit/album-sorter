import Foundation
import Testing
@testable import AlbumCore

func gray(_ value: (Int, Int) -> Int) -> [UInt8] {
    (0..<ImageHash.height).flatMap { y in
        (0..<ImageHash.width).map { x in UInt8(max(0, min(255, value(x, y)))) }
    }
}

func randomHash(_ random: inout SeededGenerator) -> ImageHash {
    ImageHash(gray: gray { _, _ in Int.random(in: 0...255, using: &random) })!
}

func photo(_ hash: ImageHash, _ width: Int = 1000, _ height: Int = 1500) -> VisualFingerprint {
    VisualFingerprint(hashes: [hash], pixelWidth: width, pixelHeight: height, duration: 0)
}

@Suite struct CaptureMetadataTests {
    @Test func trustsOnlyDatesWrittenByACamera() {
        let camera = CaptureMetadata(originalDate: "2024:05:01 23:59:00", cameraModel: "Camera X")
        #expect(camera.evidence.map(\.kind) == [.originalCapture])
        #expect(TimingRecord(assetID: "a", evidence: camera.evidence).range == DayRange(on: day("2024-05-01")))

        let saved = CaptureMetadata(originalDate: "2024-05-01T10:00:00+0900", cameraModel: " ", libraryDate: day("2024-06-01"))
        #expect(saved.evidence.map(\.kind) == [.file, .file])
        #expect(TimingRecord(assetID: "a", evidence: saved.evidence).confidence == .onHold)
    }

    @Test(arguments: ["0000:00:00 00:00:00", "", "1970:01:01 00:00:00", "어제", "2024:13:40 00:00:00"])
    func ignoresMeaninglessDates(text: String) {
        #expect(CaptureMetadata(originalDate: text, cameraModel: "Camera X").evidence.isEmpty)
    }
}

@Suite struct DuplicateTests {
    @Test func hashSurvivesBrightnessAndNoise() {
        var random = SeededGenerator(state: 5)
        let base = gray { _, _ in Int.random(in: 20...220, using: &random) }
        let changed = base.map { UInt8(Int($0) + 15 + Int.random(in: -1...1, using: &random)) }
        #expect(ImageHash(gray: base)!.distance(to: ImageHash(gray: changed)!) <= 4)
        #expect(ImageHash(gray: [1, 2]) == nil)
    }

    @Test func groupsCopiesOnly() {
        var random = SeededGenerator(state: 6)
        let (a, b) = (randomHash(&random), randomHash(&random))
        let items = [
            ("원본", photo(a)), ("다른 사진", photo(b)), ("작은 사본", photo(a, 500, 750)), ("잘라낸 사본", photo(a, 1000, 1000)),
            ("영상", VisualFingerprint(hashes: [a], pixelWidth: 1000, pixelHeight: 1500, duration: 10)),
        ]
        #expect(DuplicateFinder.groups(items.map { (id: $0.0, fingerprint: $0.1) }) == [DuplicateGroup(items: ["원본", "작은 사본"])])
    }

    @Test func videosMustMatchInEveryFrameAndLength() {
        var random = SeededGenerator(state: 8)
        let hashes = (0..<4).map { _ in randomHash(&random) }
        func video(_ hashes: [ImageHash], _ duration: Double) -> VisualFingerprint {
            VisualFingerprint(hashes: hashes, pixelWidth: 1920, pixelHeight: 1080, duration: duration)
        }
        let first = video(Array(hashes[0...2]), 30)
        #expect(DuplicateFinder.isSame(first, video(Array(hashes[0...2]), 30.1)))
        #expect(!DuplicateFinder.isSame(first, video([hashes[0], hashes[1], hashes[3]], 30)))
        let items = [("a", first), ("b", video(Array(hashes[0...2]), 45))]
        #expect(DuplicateFinder.groups(items.map { (id: $0.0, fingerprint: $0.1) }).isEmpty)
    }

    @Test func blankImagesAreNeverDuplicates() {
        let black = ImageHash(gray: gray { _, _ in 0 })!
        #expect(black.isFlat)
        #expect(!DuplicateFinder.isSame(photo(black), photo(black)))
    }

    @Test func handlesThousands() {
        var random = SeededGenerator(state: 9)
        var items = (0..<5000).map { (id: "asset-\($0)", fingerprint: photo(randomHash(&random))) }
        items.append((id: "copy", fingerprint: items[1234].fingerprint))
        let time = ContinuousClock().measure {
            #expect(DuplicateFinder.groups(items) == [DuplicateGroup(items: ["asset-1234", "copy"])])
        }
        print("DUPLICATES n=5001 time=\(time)")
    }
}

@Suite struct FrameSamplerTests {
    @Test func scansFewFramesEvenForLongVideos() {
        #expect(FrameSampler.scanTimes(duration: 0).isEmpty)
        #expect(FrameSampler.scanTimes(duration: .nan).isEmpty)
        #expect(FrameSampler.scanTimes(duration: 1).count == 3)
        let long = FrameSampler.scanTimes(duration: 7200)
        #expect(long.count == 24 && long.first! > 0 && long.last! < 7200)
        #expect(long == long.sorted())
    }

    @Test func picksDifferentScenesInOrder() {
        var random = SeededGenerator(state: 10)
        let scenes = (0..<3).map { _ in randomHash(&random) }
        let black = ImageHash(gray: gray { _, _ in 0 })!
        let hashes = [black, scenes[0], scenes[0], scenes[1], scenes[1], scenes[1], scenes[2], black]
        let chosen = FrameSampler.representatives(hashes)
        #expect(chosen == chosen.sorted())
        #expect(Set(chosen.map { hashes[$0] }) == Set(scenes) && chosen.count == 3)
        #expect(FrameSampler.representatives([black, black]) == [0])
        #expect(FrameSampler.representatives([]).isEmpty)
    }
}

actor FakeAnalyzer: AssetAnalyzer {
    var failing: Set<AssetID> = []
    var offlineAfter = Int.max
    private(set) var calls: [AssetID] = []

    func set(failing: Set<AssetID> = [], offlineAfter: Int = .max) {
        self.failing = failing
        self.offlineAfter = offlineAfter
        calls = []
    }

    func analyze(_ asset: AssetToAnalyze) throws -> LocalAnalysis {
        if calls.count >= offlineAfter { throw AnalysisError.unavailable("네트워크 없음") }
        calls.append(asset.id)
        if failing.contains(asset.id) { throw Offline() }
        return LocalAnalysis(
            metadata: CaptureMetadata(originalDate: "2024:05:01 00:00:00", cameraModel: "Camera X"),
            fingerprint: VisualFingerprint(hashes: [], pixelWidth: 1, pixelHeight: 1, duration: 0), keyTimes: []
        )
    }
}

@Suite struct AnalysisQueueTests {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/analysis.jsonl")
    let analyzer = FakeAnalyzer()

    func assets(_ count: Int, modified: Double = 0) -> [AssetToAnalyze] {
        ids(count).map {
            AssetToAnalyze(id: $0, version: AssetVersion(
                modifiedAt: Date(timeIntervalSince1970: modified), pixelWidth: 1, pixelHeight: 1, duration: 0
            ))
        }
    }

    @Test func analyzesOnlyNewAndChangedAssets() async throws {
        let queue = AnalysisQueue(store: try AnalysisStore(url: url), analyzer: analyzer)
        #expect(try await queue.run(assets(10)) == AnalysisSummary(analyzed: 10))
        // 앱을 다시 켠 상황
        await analyzer.set()
        let reopened = AnalysisQueue(store: try AnalysisStore(url: url), analyzer: analyzer)
        var next = assets(12)
        next[3] = assets(4, modified: 5)[3]
        #expect(try await reopened.run(next) == AnalysisSummary(analyzed: 3, skipped: 9))
        #expect(await analyzer.calls == ["asset-3", "asset-10", "asset-11"])
    }

    @Test func resumesAfterInterruption() async throws {
        await analyzer.set(offlineAfter: 4)
        let store = try AnalysisStore(url: url)
        let stopped = try await AnalysisQueue(store: store, analyzer: analyzer).run(assets(10))
        #expect(stopped == AnalysisSummary(analyzed: 4, stopped: "네트워크 없음"))
        await analyzer.set()
        let resumed = try await AnalysisQueue(store: AnalysisStore(url: url), analyzer: analyzer).run(assets(10))
        #expect(resumed == AnalysisSummary(analyzed: 6, skipped: 4))
    }

    @Test func retriesOnlyFailuresAndGivesUpAfterThree() async throws {
        let queue = AnalysisQueue(store: try AnalysisStore(url: url), analyzer: analyzer)
        for round in 1...4 {
            await analyzer.set(failing: ["asset-2"])
            let summary = try await queue.run(assets(5))
            #expect(summary.failed == ["asset-2"])
            #expect(await analyzer.calls.count == [5, 1, 1, 0][round - 1])
        }
        await analyzer.set()
        #expect(try await queue.run(assets(5), retryFailed: true).analyzed == 1)
    }

    @Test func cancellationKeepsFinishedWork() async throws {
        let store = try AnalysisStore(url: url)
        let queue = AnalysisQueue(store: store, analyzer: analyzer)
        let list = assets(50)
        let task = Task {
            try await queue.run(list) { finished, _ in
                if finished == 5 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        #expect(try await task.value == AnalysisSummary(analyzed: 5, stopped: "취소됨"))
        #expect(try await AnalysisStore(url: url).analyses.count == 5)
    }

    @Test func survivesHalfWrittenLastLine() async throws {
        _ = try await AnalysisQueue(store: AnalysisStore(url: url), analyzer: analyzer).run(assets(3))
        let data = try Data(contentsOf: url)
        try data.dropLast(40).write(to: url)
        let store = try AnalysisStore(url: url)
        #expect(await store.analyses.count == 2)
        #expect(try await AnalysisQueue(store: store, analyzer: analyzer).run(assets(3)).analyzed == 1)
        #expect(try await AnalysisStore(url: url).analyses.count == 3)
    }

    @Test func keepsOtherRecordsWhenALineIsDamaged() async throws {
        _ = try await AnalysisQueue(store: AnalysisStore(url: url), analyzer: analyzer).run(assets(3))
        var lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
        lines[2] = "깨진 줄"
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        let store = try AnalysisStore(url: url)
        #expect(await store.analyses.count == 2)
        #expect(await store.damagedLines == 1)
        #expect(FileManager.default.fileExists(atPath: url.path + ".damaged"))
    }

    @Test func refusesFilesFromNewerVersions() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "{\"schema\":99}\n".write(to: url, atomically: true, encoding: .utf8)
        #expect(throws: StoreError.unsupportedSchema(99)) { try AnalysisStore(url: url) }
    }

    @Test func userKnowledgeSurvivesReanalysisAndWins() async throws {
        let store = try AnalysisStore(url: url)
        let correction = Evidence(kind: .user, range: DayRange(on: day("2022-03-03")), note: "사용자 수정")
        try await store.save(user: TimingRecord(assetID: "asset-0", evidence: [correction], shoot: "S"))
        try await store.save(Precedence(earlier: "asset-1", later: "asset-0"))
        try await store.save(Precedence(earlier: "asset-0", later: "asset-1"))
        _ = try await AnalysisQueue(store: store, analyzer: analyzer).run(assets(2))
        _ = try await AnalysisQueue(store: store, analyzer: analyzer).run(assets(2, modified: 9))

        let reopened = try AnalysisStore(url: url)
        let records = await reopened.timingRecords(for: ["asset-0", "asset-1"], today: day("2026-01-01"))
        #expect(records[0].range == DayRange(on: day("2022-03-03")) && records[0].shoot == "S")
        #expect(records[1].range == DayRange(on: day("2024-05-01")))
        #expect(await reopened.precedences == [Precedence(earlier: "asset-0", later: "asset-1")])
    }

    @Test func compactsOldRecordsWithoutLosingAny() async throws {
        let store = try AnalysisStore(url: url)
        for round in 0..<8 {
            _ = try await AnalysisQueue(store: store, analyzer: analyzer).run(assets(200, modified: Double(round)))
        }
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").count
        #expect(lines < 1100)
        let reopened = try AnalysisStore(url: url)
        #expect(await reopened.analyses.count == 200)
        #expect(await reopened.analyses["asset-7"]?.version.modifiedAt == Date(timeIntervalSince1970: 7))
    }
}
