import XCTest
@testable import AlbumCore

final class ReviewTests: XCTestCase {
    func row(_ name: String, _ year: Int) -> TimingRecord {
        TimingRecord(assetID: name, evidence: [Evidence(kind: .user, range: DayRange(year: year, month: nil, day: nil)!, note: "")])
    }
    func testNoDatesFromHints() {
        let x = TimingRecord(assetID: "x", evidence: [Evidence(kind: .posted, range: DayRange(on: Day(2021,1,1)!), note: "")])
        XCTAssertNil(x.trustedRange)
        var conflict = row("c", 2022)
        conflict.evidence += x.evidence
        XCTAssertNil(conflict.trustedRange)
        let records = ["x":x,"a":row("a",2024),"b":row("b",2020)]
        XCTAssertEqual(ReviewOrder.preview(["a","x","b"], records: records), ["b","x","a"])
    }
    func testNoChainOrInputOrderDependency() {
        let rows = [[Float](arrayLiteral: 1,0), [0.9,0.4], [0.65,0.76]].enumerated().map {
            (id: String($0.offset), features: [SceneFeature(whole: FeatureVector($0.element)!, person: nil)])
        }
        let groups = ReviewIndex(rows).groups(limit: 0.6, k: 3, records: [:])
        XCTAssertEqual(groups.map(\.items.count).sorted(), [1,2])
        XCTAssertEqual(ReviewIndex(Array(rows.reversed())).groups(limit: 0.6, k: 3, records: [:]), groups)
        let dated = ["0":row("0",2021),"1":row("1",2022),"2":row("2",2023)]
        XCTAssertEqual(ReviewIndex(rows).groups(limit: 0.6, k: 3, records: dated).count, 3)
    }
    func testSuggestedRangeNeedsDirectEvidenceAndFitsBound() {
        let f = SceneFeature(whole: FeatureVector([1, 0])!, person: nil)
        let graph = ReviewIndex([("a", [f]), ("b", [f])])
        let hint = Evidence(kind: .posted, range: DayRange(on: Day(2020,1,1)!), note: "")
        let b = TimingRecord(assetID: "b", evidence: [hint])
        XCTAssertNil(graph.suggestions(["a":row("a",2022), "b":b])["b"])
        XCTAssertEqual(graph.suggestions(["a":row("a",2019), "b":b])["b"], ["a"])
        XCTAssertNil(b.trustedRange)
        let weak = Evidence(kind: .fileName, range: DayRange(on: Day(2019,1,1)!), note: "")
        XCTAssertTrue(graph.suggestions(["a":TimingRecord(assetID:"a", evidence:[weak]), "b":b]).isEmpty)
    }

    func testDistanceLanes() {
        for n in [1,7,8,9,16,21,768] {
            let a = [Float](repeating: 1, count: n)
            let b = [Float](repeating: 0, count: n)
            XCTAssertEqual(SceneGrouper.distance(a,b), Float(n).squareRoot(), accuracy: 0.0001)
        }
        XCTAssertNil(FeatureVector([1,.nan]))
    }

    func testSharedOpeningDoesNotMergeVideos() {
        let a = SceneFeature(whole: FeatureVector([1,0])!, person: nil)
        let b = SceneFeature(whole: FeatureVector([0,1])!, person: nil)
        let c = SceneFeature(whole: FeatureVector([0,-1])!, person: nil)
        let graph = ReviewIndex([("a",[a,b]), ("b",[a,c])])
        XCTAssertEqual(graph.groups(limit: 0.60, k: 6, records: [:]).count, 2)
    }

    func testLargePreviewPreservesMembers() {
        let order = (0..<5000).map { String($0) }
        let records = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, row($0.element, 2025 - $0.offset % 6)) })
        let result = ReviewOrder.preview(order, records: records)
        XCTAssertEqual(result.sorted(), order.sorted())
        XCTAssertEqual(ReviewOrder.preview(result, records: records), result)
    }
}


extension ReviewTests {
    func testDraftDoesNotPromotePostingOrFileDates() {
        let photo = SceneFeature(whole: FeatureVector([1,0])!, person: nil)
        let graph = ReviewIndex([("post",[photo]), ("hint",[photo]), ("similar",[photo])])
        let old = DayRange(on: Day(2020,1,1)!)
        let recent = DayRange(on: Day(2022,1,1)!)
        let records = [
            "post": TimingRecord(assetID: "post", evidence: [Evidence(kind: .posted, range: old, note: "")]),
            "hint": TimingRecord(assetID: "hint", evidence: [Evidence(kind: .fileName, range: recent, note: "")])
        ]
        let order = ["post", "missing", "similar", "hint"]
        let draft = graph.draft(order: order, records: records, book: nil, limit: 0.6)
        XCTAssertEqual(draft.map(\.id), ["hint","post","missing"])
        XCTAssertEqual(draft.first?.items, ["hint","similar"])
        XCTAssertEqual(draft.flatMap(\.items).sorted(), order.sorted())
        XCTAssertNil(draft[1].period)
        XCTAssertEqual(ReviewOrder.preview(order, records: records), order)
    }
}
