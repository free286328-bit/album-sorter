import Foundation
import Testing
@testable import AlbumCore

private let today = day("2026-12-27")

@Suite struct DateTextTests {
    @Test(arguments: [
        ("2023.04.15", "2023-04-15"), ("2023-4-5", "2023-04-05"), ("2023년 4월 15일 촬영", "2023-04-15"),
        ("IMG_20230415_190512.jpg", "2023-04-15"), ("KakaoTalk_20230415_190512123.jpg", "2023-04-15"),
        ("230415 공연 (3).jpg", "2023-04-15"), ("23.04.15", "2023-04-15"),
        ("April 15, 2023", "2023-04-15"), ("15th apr 2023", "2023-04-15"), ("2024/02/29", "2024-02-29"),
    ])
    func readsWrittenDates(text: String, expected: String) {
        #expect(DateText.days(in: text, upTo: today) == [day(expected)])
    }

    @Test(arguments: [
        "IMG_1234.JPG", "4월 15일", "2023", "20231345", "2023.02.29", "090415", "271231", "2027.01.01",
        "010-2304-1588", "1.23.04.15", "0F3A2304-1511-4C21-A7B0-230415AABBCC.jpg", "1920x1080", "",
    ])
    func ignoresEverythingElse(text: String) {
        #expect(DateText.days(in: text, upTo: today).isEmpty)
    }

    @Test func findsSeveralDates() {
        #expect(DateText.days(in: "2023.04.15 - 2023.04.17", upTo: today) == [day("2023-04-15"), day("2023-04-17")])
    }
}

@Suite struct AnalysisEvidenceTests {
    private func evidence(
        _ metadata: CaptureMetadata = CaptureMetadata(), file: String? = nil, screen: [String] = []
    ) -> [Evidence] {
        LocalAnalysis(
            metadata: metadata, fingerprint: photo(ImageHash(gray: gray { x, _ in x * 20 })!), keyTimes: [],
            fileName: file, screenText: screen
        ).evidence(today: today)
    }

    @Test func fileNameAloneIsOnlyAnEstimate() {
        let record = TimingRecord(assetID: "a", evidence: evidence(file: "230415.jpg"))
        #expect(record.confidence == .estimated)
        let both = TimingRecord(assetID: "a", evidence: evidence(file: "230415.jpg", screen: ["2023.04.15"]))
        #expect(both.confidence == .high)
        let contradicting = TimingRecord(assetID: "a", evidence: evidence(file: "230415.jpg", screen: ["2023.04.16"]))
        #expect(contradicting.confidence == .onHold)
    }

    @Test func savedDatesAndMixedDatesDecideNothing() {
        #expect(evidence(file: "Screenshot_20230415-190512.png").map(\.kind) == [.file])
        #expect(evidence(file: "KakaoTalk_20230415_190512.jpg").map(\.kind) == [.file])
        #expect(evidence(screen: ["2023.04.15", "2023.05.20"]).isEmpty)
    }

    @Test func recordingTimeIsNotADate() {
        // 11-05-22는 11시 5분 22초다. 2011년 5월 22일로 읽으면 안 된다.
        let result = evidence(file: "ScreenRecording_12-20-2026 11-05-22 AM_1.mp4")
        #expect(result.map(\.kind) == [.file])
        #expect(result.map(\.range) == [DayRange(on: day("2026-12-20"))])
    }

    @Test func cameraDateWinsOverWrittenDates() {
        let camera = CaptureMetadata(originalDate: "2024:05:01 10:00:00", cameraModel: "Camera X")
        #expect(evidence(camera, file: "230415.jpg", screen: ["2023.04.15"]).map(\.kind) == [.originalCapture])
    }
}

@Suite struct SceneGroupTests {
    private func vector(_ center: [Float], noise: Float, _ random: inout SeededGenerator) -> FeatureVector {
        FeatureVector(center.map { $0 + Float.random(in: -noise...noise, using: &random) })!
    }

    @Test func separatesDifferentShoots() {
        var random = SeededGenerator(state: 7)
        let centers = (0..<20).map { _ in (0..<768).map { _ in Float.random(in: -1...1, using: &random) } }
        var items: [(id: AssetID, features: [SceneFeature])] = []
        for number in 0..<200 {
            let feature = SceneFeature(whole: vector(centers[number % 20], noise: 0.3, &random), person: nil)
            items.append((id: "\(number % 20)-\(number)", features: [feature]))
        }
        items.shuffle(using: &random)
        items.append((id: "계산하지 못함", features: []))
        let groups = SceneGrouper.groups(items, maximumDistance: 0.6)
        #expect(groups.count == 20)
        #expect(groups.allSatisfy { Set($0.items.map { $0.split(separator: "-")[0] }).count == 1 })
        #expect(groups.map(\.items.count).reduce(0, +) == 200)
    }

    /// 모든 사진이 서로 가까운 앨범에서도 한 묶음으로 뭉치지 않는다.
    @Test func limitFollowsTheAlbum() {
        var random = SeededGenerator(state: 11)
        let common = (0..<768).map { _ in Float.random(in: -1...1, using: &random) }
        let centers = (0..<40).map { _ in common.map { $0 + Float.random(in: -0.3...0.3, using: &random) } }
        let items = (0..<600).map { number in
            (id: "\(number % 40)-\(number)",
             features: [SceneFeature(whole: vector(centers[number % 40], noise: 0.1, &random), person: nil)])
        }
        let distances = SceneGrouper.sortedDistances(items.map(\.features))
        #expect(distances.count == 600 * 599 / 2)
        #expect(SceneGrouper.groups(items, maximumDistance: 0.6).count == 1)
        let groups = SceneGrouper.groups(items, maximumDistance: SceneGrouper.limit(distances, fraction: 0.015))
        #expect((40...200).contains(groups.count), "묶음 \(groups.count)개")
        #expect(groups.allSatisfy { Set($0.items.map { $0.split(separator: "-")[0] }).count == 1 })
        #expect(SceneGrouper.limit([], fraction: 0.5) == 0)
        #expect(SceneGrouper.limit([0.1, 0.9], fraction: 0.9, ceiling: 0.6) == 0.6)
    }

    @Test func videoMatchesByItsClosestScene() {
        var random = SeededGenerator(state: 8)
        let centers = (0..<3).map { _ in (0..<64).map { _ in Float.random(in: -1...1, using: &random) } }
        let scenes = centers.map { SceneFeature(whole: vector($0, noise: 0.05, &random), person: nil) }
        let groups = SceneGrouper.groups([("video", scenes), ("photo", [scenes[2]])], maximumDistance: 0.3)
        #expect(groups == [SceneGroup(items: ["video", "photo"])])
    }

    @Test func compactVectorKeepsDistances() {
        var random = SeededGenerator(state: 9)
        let values = (0..<768).map { _ in Float.random(in: -1...1, using: &random) }
        let length = values.reduce(0) { $0 + $1 * $1 }.squareRoot()
        let error = zip(FeatureVector(values)!.unit, values).map { abs($0 - $1 / length) }.max()!
        #expect(error < 0.001)
        #expect(FeatureVector([0, 0]) == nil)
    }

    @Test func spreadsOnlyAgreeingDates() {
        func dated(_ id: AssetID, _ text: String) -> TimingRecord {
            TimingRecord(assetID: id, evidence: [Evidence(kind: .originalCapture, range: DayRange(on: day(text)), note: "")])
        }
        let records = [dated("a", "2023-04-15"), dated("b", "2023-04-16"), TimingRecord(assetID: "c"),
                       dated("d", "2021-01-01"), dated("e", "2023-01-01"), TimingRecord(assetID: "f"), TimingRecord(assetID: "g")]
        let result = GroupDating.spread(records, groups: [
            SceneGroup(items: ["a", "b", "c"]), SceneGroup(items: ["d", "e", "f"]), SceneGroup(items: ["g"]),
        ])
        #expect(result.map(\.assetID) == records.map(\.assetID))
        #expect(result[2].range == DayRange(earliest: day("2023-04-15"), latest: day("2023-04-16")))
        #expect(result[2].confidence == .estimated)
        #expect(result[0] == records[0])
        #expect(result[5].confidence == .onHold)
        #expect(result[6].evidence.isEmpty)
    }

    @Test func partialDatesBecomePeriods() {
        #expect(DayRange(year: 2023, month: nil, day: nil) == DayRange(earliest: day("2023-01-01"), latest: day("2023-12-31")))
        #expect(DayRange(year: 2024, month: 2, day: nil) == DayRange(earliest: day("2024-02-01"), latest: day("2024-02-29")))
        #expect(DayRange(year: 2023, month: 12, day: nil)?.latest == day("2023-12-31"))
        #expect(DayRange(year: 2023, month: 4, day: 15)?.isSingleDay == true)
        #expect(DayRange(year: 2023, month: 4, day: 31) == nil)
        #expect(DayRange(year: 2023, month: nil, day: 3) == nil)
    }
}

@Suite struct PostedDateTests {
    /// 트위터 개발자 저장소에 공개된 API 응답 예시의 사진 주소와 번호.
    @Test func decodesThePublishedExample() {
        #expect(PostedDate.number("CcVSOwJVIAAKwE6") == 704_059_330_149_031_936)
        #expect(PostedDate.day(fileName: "CcVSOwJVIAAKwE6.jpg", upTo: today) == day("2016-02-29"))
        #expect(PostedDate.day(fileName: "user_704059330149031936_1.jpg", upTo: today) == day("2016-02-29"))
    }

    @Test(arguments: [
        "IMG_1234.JPG", "CcVSOwJVIBAKwE6.jpg", "0F3A2304-1511-4C21-A7B0-230415AABBCC.jpg", "99999999999999999.jpg",
        "aCcVSOwJVIAAKwE6.jpg", "",
    ])
    func ignoresOtherNames(name: String) {
        #expect(PostedDate.day(fileName: name, upTo: today) == nil)
    }

    @Test func onlyLimitsTheShootingDay() {
        let result = LocalAnalysis(
            metadata: CaptureMetadata(libraryDate: day("2024-01-01")),
            fingerprint: photo(ImageHash(gray: gray { x, _ in x * 20 })!), keyTimes: [],
            fileName: "CcVSOwJVIAAKwE6.jpg", screenText: ["2024.05.05"]
        )
        let record = TimingRecord(assetID: "a", evidence: result.evidence(today: today))
        #expect(record.evidence.map(\.kind) == [.file, .posted], "저장한 날보다 늦은 날짜는 버린다")
        #expect(record.range == DayRange(earliest: nil, latest: day("2016-02-29")))
        #expect(record.confidence == .onHold)

        let dated = TimingRecord(assetID: "b", evidence: [Evidence(kind: .user, range: DayRange(on: day("2016-02-28")), note: "")])
        let later = TimingRecord(assetID: "c", evidence: [Evidence(kind: .user, range: DayRange(on: day("2016-03-05")), note: "")])
        let near = GroupDating.spread([record, dated], groups: [SceneGroup(items: ["a", "b"])])
        #expect(near[0].range == DayRange(on: day("2016-02-28")))
        let impossible = GroupDating.spread([record, later], groups: [SceneGroup(items: ["a", "c"])])
        #expect(impossible[0] == record)
    }
}

@Suite struct ReferenceBookTests {
    private func book(_ entries: String) throws -> ReferenceBook {
        try ReferenceBook(Data(#"{"schema":1,"entries":[\#(entries)]}"#.utf8))
    }
    private let tour = #"{"id":"a","name":"가상 투어","kind":"performance","start":"2023-04-15","end":"2023-04-16","keywords":["SAMPLE TOUR"],"sources":["https://example.com/a"]}"#
    private let period = #"{"id":"b","name":"빨간 머리","kind":"period","start":"2022-01-01","end":"2022-03-01","hair":"빨강","sources":["https://example.com/b"]}"#

    @Test func matchesNamesOnScreen() throws {
        let book = try book(tour + "," + period)
        #expect(book.entries.map(\.id) == ["b", "a"])
        #expect(book.matches(["2023 sample-tour in Seoul"]).map(\.id) == ["a"])
        #expect(book.evidence(["SAMPLE TOUR"]).first?.range == DayRange(earliest: day("2023-04-15"), latest: day("2023-04-16")))
        #expect(book.evidence(["관계없는 글자"]).isEmpty)
    }

    @Test func periodUsesTheWiderPossibleDates() throws {
        let wide = period.replacingOccurrences(
            of: #""hair""#, with: #""possibleStart":"2021-12-01","possibleEnd":"2022-04-01","note":"주의","hair""#
        )
        let entry = try book(wide).entries[0]
        #expect(entry.range == DayRange(earliest: day("2021-12-01"), latest: day("2022-04-01")))
        #expect(entry.note == "주의")
        #expect(try book(period).entries[0].range == DayRange(earliest: day("2022-01-01"), latest: day("2022-03-01")))
    }

    /// 실제 활동 시기 파일은 저장소에 넣지 않는다. 경로를 알려 주면 읽히는지만 확인한다.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["REFERENCE_FILE"] != nil))
    func readsTheLocalFile() throws {
        let path = ProcessInfo.processInfo.environment["REFERENCE_FILE"]!
        #expect(try !ReferenceBook(Data(contentsOf: URL(fileURLWithPath: path))).entries.isEmpty)
    }

    @Test func leavesOutWhatStartedAfterThePost() throws {
        let book = try book(
            #"{"id":"a","name":"A","kind":"event","start":"2023-01-01","end":"2023-01-01","sources":[]},"#
                + #"{"id":"b","name":"B","kind":"event","start":"2024-01-01","end":"2024-01-01","sources":[]}"#
        )
        #expect(book.entries(startingBy: day("2023-12-31")).map(\.id) == ["a"])
        #expect(book.entries(startingBy: day("2024-01-01")).map(\.id) == ["a", "b"])
        #expect(book.entries(startingBy: nil).count == 2)
    }

    @Test func ambiguousNamesAreNotEvidence() throws {
        let again = tour.replacingOccurrences(of: #""a""#, with: #""c""#).replacingOccurrences(of: "2023", with: "2024")
        let book = try book(tour + "," + again)
        #expect(book.matches(["SAMPLE TOUR"]).count == 2)
        #expect(book.evidence(["SAMPLE TOUR"]).isEmpty)
    }

    @Test func refusesBrokenFiles() {
        #expect(throws: (any Error).self) { try book(tour + "," + tour) }
        #expect(throws: (any Error).self) { try book(tour.replacingOccurrences(of: "2023-04-16", with: "2023-04-01")) }
        #expect(throws: (any Error).self) { try ReferenceBook(Data(#"{"schema":2,"entries":[]}"#.utf8)) }
    }
}

@Suite struct AnalysisReportTests {
    @Test func containsNoFileNames() {
        let result = LocalAnalysis(
            metadata: CaptureMetadata(), fingerprint: photo(ImageHash(gray: gray { x, _ in x * 20 })!), keyTimes: [],
            fileName: "비밀이름_230415.JPG", screenText: ["읽은 글자"]
        )
        let version = AssetVersion(modifiedAt: nil, pixelWidth: 1, pixelHeight: 1, duration: 0)
        let entry = AnalysisEntry(assetID: "a", version: version, result: result, failure: nil, attempts: 1)
        let report = AnalysisReport(
            order: ["a", "b"], entries: ["a": entry],
            records: [TimingRecord(assetID: "a", evidence: result.evidence(today: today)), TimingRecord(assetID: "b")],
            groups: [SceneGroup(items: ["a"])], duplicates: []
        )
        #expect(report.confidences == [.estimated: 1, .onHold: 1])
        #expect(report.text.contains("가4_06.A3 1"))
        #expect(!report.text.contains("비밀") && !report.text.contains("230415") && !report.text.contains("읽은"))
        #expect(AnalysisReport.shape("IMG_1234.JPG") == "A3_04.A3")
    }
}
