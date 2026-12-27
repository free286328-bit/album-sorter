import AlbumCore
import Photos
import XCTest
@testable import Probe

/// 시뮬레이터의 실제 PhotoKit으로 핵심 가정을 확인한다. 실행 전에 사진 권한을 허용해 두어야 한다.
final class PhotoLibraryTests: XCTestCase {
    private let library = PhotoKitLibrary()

    override func setUpWithError() throws {
        // 권한이 없으면 허용 창이 떠서 테스트가 멈추므로 바로 실패시킨다.
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized else {
            print("PROBE photo authorization status:", status.rawValue)
            throw PhotoKitError.notAuthorized
        }
    }

    private func makeService() throws -> ReorderService {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        return ReorderService(
            library: library, store: try FileOrderStore(directory: directory), isWritable: TestAlbum.isWritable
        )
    }

    func testUserAlbumCanBeRearranged() async throws {
        let id = try await TestAlbum.create(count: 3)
        let state = try await library.state(albumID: id)
        XCTAssertTrue(state.canRearrange)
        XCTAssertEqual(state.order.count, 3)
    }

    /// PhotoKit이 이동을 묶어 요청할 때 가끔 어긋나므로 여러 번 반복한다.
    func testRepeatedShufflesAndRestore() async throws {
        let service = try makeService()
        for (count, rounds) in [(12, 25), (100, 8)] {
            let id = try await TestAlbum.create(count: count)
            let original = try await library.state(albumID: id).order
            var changes: [Int] = []
            var firstSnapshot: UUID?
            for round in 1...rounds {
                let current = try await library.state(albumID: id).order
                let target = round == 1 ? current.reversed() : current.shuffled()
                let result = try await service.apply(target: target, basedOn: current, albumID: id)
                guard case .applied(let snapshotID, _, let changeCount) = result else { continue }
                firstSnapshot = firstSnapshot ?? snapshotID
                changes.append(changeCount)
                let after = try await library.state(albumID: id).order
                XCTAssertEqual(after, target)
            }
            print("PROBE n=\(count) changes per reorder:", changes)
            _ = try await service.restore(snapshotID: XCTUnwrap(firstSnapshot))
            let restored = try await library.state(albumID: id).order
            XCTAssertEqual(restored, original)
        }
    }

    /// 날짜순과 다른 순서가 그대로 읽혀야 사용자 지정 순서를 읽는다고 말할 수 있다.
    func testFetchReturnsCustomOrderRatherThanDateOrder() async throws {
        let id = try await TestAlbum.create(count: 6)
        let original = try await library.state(albumID: id).order
        let target = [3, 0, 5, 1, 4, 2].map { original[$0] }
        _ = try await makeService().apply(target: target, basedOn: original, albumID: id)
        let dates = try library.assets(albumID: id).map { $0.creationDate ?? .distantPast }
        let order = try await library.state(albumID: id).order
        XCTAssertEqual(order, target)
        XCTAssertNotEqual(dates, dates.sorted())
        XCTAssertNotEqual(dates, dates.sorted(by: >))
    }

    func testLargeAlbum() async throws {
        let service = try makeService()
        let id = try await TestAlbum.create(count: 600)
        let original = try await library.state(albumID: id).order
        XCTAssertEqual(original.count, 600)
        let target = original.shuffled()
        let started = Date()
        let result = try await service.apply(target: target, basedOn: original, albumID: id)
        print("PROBE 600 shuffled apply seconds:", Date().timeIntervalSince(started), result)
        let after = try await library.state(albumID: id).order
        XCTAssertEqual(after, target)
    }

    func testAlbumWithoutTestTitleIsNeverChanged() async throws {
        let id = try await TestAlbum.create(title: "다른 앨범", count: 3)
        let original = try await library.state(albumID: id).order
        do {
            _ = try await makeService().apply(target: original.reversed(), basedOn: original, albumID: id)
            XCTFail("보호되지 않은 앨범이 변경되었습니다")
        } catch ReorderError.albumNotAllowed {}
        let after = try await library.state(albumID: id).order
        XCTAssertEqual(after, original)
    }
}
