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
    func testLargePreviewPreservesMembers() {
        let order = (0..<5000).map { String($0) }
        let records = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, row($0.element, 2025 - $0.offset % 6)) })
        let result = ReviewOrder.preview(order, records: records)
        XCTAssertEqual(result.sorted(), order.sorted())
        XCTAssertEqual(ReviewOrder.preview(result, records: records), result)
    }
}
