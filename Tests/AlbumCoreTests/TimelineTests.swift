import Foundation
import Testing
@testable import AlbumCore

func day(_ text: String) -> Day { Day(text)! }
func range(_ from: String, _ to: String) -> DayRange { DayRange(earliest: day(from), latest: day(to))! }

func record(
    _ id: AssetID, _ from: String, _ to: String? = nil, kinds: [Evidence.Kind] = [.event, .visual],
    event: String? = nil, shoot: String? = nil
) -> TimingRecord {
    TimingRecord(
        assetID: id,
        evidence: kinds.map { Evidence(kind: $0, range: range(from, to ?? from), note: "") },
        event: event, shoot: shoot
    )
}

@Suite struct TimingTests {
    @Test func daysRoundTripAndRejectInvalidDates() throws {
        for number in stride(from: -200_000, through: 200_000, by: 37) {
            let value = Day(number: number)
            #expect(Day(value.description) == value || number < -719_000)
        }
        #expect(day("1970-01-01").number == 0)
        #expect(day("2024-03-01").number - day("2024-02-28").number == 2)
        #expect(Day("2023-02-29") == nil)
        #expect(Day("2023-13-01") == nil)
        let coded = try JSONDecoder().decode(DayRange.self, from: JSONEncoder().encode(range("2024-01-02", "2024-02-03")))
        #expect(coded == range("2024-01-02", "2024-02-03"))
    }

    @Test func confidenceFollowsEvidence() {
        #expect(record("a", "2024-01-01", kinds: [.originalCapture]).confidence == .confirmed)
        #expect(record("a", "2024-01-01", kinds: [.user]).confidence == .confirmed)
        #expect(record("a", "2024-01-01", "2024-02-01", kinds: [.user]).confidence == .high)
        #expect(record("a", "2024-01-01", kinds: [.event, .visual]).confidence == .high)
        #expect(record("a", "2024-01-01", "2024-03-01", kinds: [.visual]).confidence == .estimated)
        #expect(TimingRecord(assetID: "a").confidence == .onHold)
    }

    @Test func fileDateAndPostDateAreNotShootingDates() {
        #expect(record("a", "2024-01-01", kinds: [.file]).confidence == .onHold)
        #expect(record("a", "2024-01-01", kinds: [.file]).range == nil)
        let posted = record("a", "2024-01-01", kinds: [.posted])
        #expect(posted.confidence == .onHold)
        #expect(posted.range?.earliest == nil)
        var narrowed = record("a", "2023-12-01", "2024-02-01", kinds: [.visual])
        narrowed.evidence.append(Evidence(kind: .posted, range: DayRange(on: day("2024-01-10")), note: ""))
        #expect(narrowed.range == range("2023-12-01", "2024-01-10"))
        #expect(narrowed.confidence == .estimated)
    }

    @Test func contradictingEvidenceIsHeldUntilUserDecides() {
        var item = record("a", "2024-01-01", kinds: [.event])
        item.evidence.append(Evidence(kind: .visual, range: range("2022-01-01", "2022-02-01"), note: ""))
        #expect(item.hasConflict)
        #expect(item.confidence == .onHold)
        item.evidence.append(Evidence(kind: .user, range: DayRange(on: day("2022-01-15")), note: ""))
        #expect(!item.hasConflict)
        #expect(item.confidence == .confirmed)
    }
}

@Suite struct TimelineSorterTests {
    let album = [
        record("a", "2023-01-01"), record("b", "2023-03-01", shoot: "S"), record("c", "2023-03-01", shoot: "S"),
        record("d", "2023-06-01", event: "콘서트"), record("e", "2023-09-01"),
    ]
    let order = ["a", "b", "c", "d", "e"]

    func propose(_ new: [TimingRecord], precedences: [Precedence] = []) -> Proposal {
        TimelineSorter(records: album + new, precedences: precedences)
            .propose(order: order + new.map(\.assetID), unsorted: Set(new.map(\.assetID)))
    }

    @Test func insertsByDateWithoutMovingExistingItems() {
        let result = propose([record("new", "2023-04-15")])
        #expect(result.order == ["a", "b", "c", "new", "d", "e"])
        #expect(result.placements == [Placement(assetID: "new", after: "c", reason: .timing, equallyGoodSlots: 1)])
    }

    @Test func insertsAtBothEnds() {
        #expect(propose([record("new", "2020-01-01")]).order.first == "new")
        #expect(propose([record("new", "2025-01-01")]).order.last == "new")
    }

    @Test func keepsSameShootAndEventTogether() {
        let shoot = propose([TimingRecord(assetID: "new", shoot: "S")])
        #expect(shoot.order == ["a", "b", "c", "new", "d", "e"])
        #expect(shoot.placements[0].reason == .sameShoot)
        #expect(propose([record("new", "2023-05-20", "2023-06-10", event: "콘서트")]).order == ["a", "b", "c", "d", "new", "e"])
    }

    @Test func doesNotSplitAShoot() {
        #expect(propose([record("new", "2023-02-01", "2023-04-01")]).order.firstIndex(of: "new") != 2)
    }

    @Test func leavesUnknownItemsAtTheEndAndReportsThem() {
        let result = propose([record("new", "2025-01-01"), TimingRecord(assetID: "unknown")])
        #expect(result.order == order + ["new", "unknown"])
        #expect(result.onHold == ["unknown"])
    }

    @Test func followsUserPrecedenceOverEstimates() {
        let new = record("new", "2023-08-01", kinds: [.visual])
        #expect(propose([new], precedences: [Precedence(earlier: "new", later: "b")]).order == ["a", "new", "b", "c", "d", "e"])
    }

    @Test func placesItemsThatDependOnOtherNewItems() {
        let new = [TimingRecord(assetID: "y", shoot: "N"), record("x", "2023-07-01", shoot: "N")]
        #expect(propose(new).order == ["a", "b", "c", "d", "x", "y", "e"])
    }

    @Test func placesUnanchoredGroupOnce() {
        let new = [TimingRecord(assetID: "x", shoot: "N"), TimingRecord(assetID: "y", shoot: "N")]
        #expect(propose(new).order == order + ["x", "y"])
    }

    @Test func suggestsButDoesNotMoveMisplacedItems() {
        let sorter = TimelineSorter(records: album)
        let wrong = ["a", "e", "b", "c", "d"]
        let result = sorter.propose(order: wrong, unsorted: [])
        #expect(result.order == wrong)
        #expect(result.suggestions == [Suggestion(assetID: "e", conflictsWith: ["b", "c", "d"])])
        #expect(sorter.propose(order: wrong, unsorted: [], accepted: ["e"]).order == order)
    }

    @Test func estimatesDoNotTriggerSuggestions() {
        let weak = record("w", "2020-01-01", "2020-02-01", kinds: [.visual])
        #expect(TimelineSorter(records: album + [weak]).propose(order: order + ["w"], unsorted: []).suggestions.isEmpty)
    }

    /// 1/5을 새 자료로 떼어 두고 다시 넣는다. 합성 자료이므로 AI 분석의 정확도와는 무관하다.
    @Test(arguments: [600, 5000]) func holdOut(count: Int) {
        var random = SeededGenerator(state: 3)
        var records: [TimingRecord] = []
        for index in 0..<count {
            let center = 18_000 + index * 2000 / count
            let slack = [0, 0, 5, 30, 90].randomElement(using: &random)!
            let low = center - Int.random(in: 0...slack, using: &random)
            let range = DayRange(earliest: Day(number: low), latest: Day(number: low + slack))!
            let kinds: [Evidence.Kind] = index % 10 == 9 ? [.file] : slack > 5 ? [.visual] : [.visual, .event]
            records.append(TimingRecord(
                assetID: "asset-\(index)",
                evidence: kinds.map { Evidence(kind: $0, range: range, note: "") },
                shoot: index % 10 == 9 ? nil : "shoot-\(index / 4)"
            ))
        }
        let truth = records.map(\.assetID)
        let unsorted = Set(truth.enumerated().filter { $0.offset % 5 == 2 }.map(\.element))
        let start = truth.filter { !unsorted.contains($0) } + unsorted.sorted()
        let clock = ContinuousClock()
        var result: Proposal!
        let time = clock.measure { result = TimelineSorter(records: records).propose(order: start, unsorted: unsorted) }

        #expect(Set(result.order) == Set(truth) && result.order.count == count)
        #expect(result.order.filter { !unsorted.contains($0) } == truth.filter { !unsorted.contains($0) })
        #expect(result.suggestions.isEmpty)
        let score = OrderEvaluation.pairwiseAgreement(result.order, reference: truth, items: unsorted)
        #expect(score > 0.98)
        print("HOLDOUT n=\(count) agreement=\(score) time=\(time)")
    }
}
