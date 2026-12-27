import AlbumCore
import Photos
import XCTest
@testable import Probe

/// 순서 변경 방법별로, 적용 직후부터 시간이 지나며 읽히는 순서를 기록한다. 통과 여부가 아니라 원인을 찾기 위한 실험이다.
final class ReorderExperiments: XCTestCase {
    private enum Method: String, CaseIterable {
        case manyMovesInOneChange, oneMovePerChange, removeAndInsert, replaceAll
    }

    private let library = PhotoKitLibrary()

    func testMethods() async throws {
        for count in [12, 100] {
            for method in Method.allCases {
                let id = try await TestAlbum.create(title: "\(TestAlbum.titlePrefix) \(method.rawValue) \(count)", count: count)
                var random = SystemRandomNumberGenerator()
                for round in 1...(count == 12 ? 4 : 2) {
                    let before = try await library.state(albumID: id).order
                    let target = round == 1 ? before.reversed() : before.shuffled(using: &random)
                    try await apply(method, id: id, before: before, target: target)
                    var readings: [String] = []
                    for wait in [0, 100, 400, 1500, 3000] {
                        try await Task.sleep(for: .milliseconds(wait))
                        let now = try await library.state(albumID: id).order
                        readings.append(describe(now, before: before, target: target))
                        if now == target && wait > 0 { break }
                    }
                    print("PROBE \(method.rawValue) n=\(count) round=\(round):", readings.joined(separator: " | "))
                }
            }
        }
    }

    private func describe(_ now: [AssetID], before: [AssetID], target: [AssetID]) -> String {
        if now == target { return "target" }
        if now == before { return "before" }
        let right = zip(now, target).filter { $0 == $1 }.count
        let detail = now.count <= 12 ? " got=\(now.map { target.firstIndex(of: $0) ?? -1 })" : ""
        return "other(count=\(now.count), right=\(right)\(detail))"
    }

    private func apply(_ method: Method, id: String, before: [AssetID], target: [AssetID]) async throws {
        let moves = try OrderPlanner.moves(from: before, to: target)
        switch method {
        case .manyMovesInOneChange:
            try await library.apply(moves, albumID: id, expected: before)
        case .oneMovePerChange:
            var order = before
            for move in moves {
                let current = try await library.state(albumID: id).order
                if current != order { print("PROBE oneMovePerChange stale read before move") }
                let assets = PHAsset.fetchAssets(in: album(id), options: nil)
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCollectionChangeRequest(for: self.album(id), assets: assets)?
                        .moveAssets(at: IndexSet(integer: move.from), to: move.to)
                }
                order = OrderPlanner.applying([move], to: order)
            }
        case .removeAndInsert, .replaceAll:
            let assets = PHAsset.fetchAssets(in: album(id), options: nil)
            let byID = Dictionary(uniqueKeysWithValues: try library.assets(albumID: id).map { ($0.localIdentifier, $0) })
            let sorted = target.compactMap { byID[$0] } as NSArray
            let all = IndexSet(integersIn: 0..<before.count)
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCollectionChangeRequest(for: self.album(id), assets: assets)
                if method == .replaceAll {
                    request?.replaceAssets(at: all, withAssets: sorted)
                } else {
                    request?.removeAssets(at: all)
                    request?.insertAssets(sorted, at: all)
                }
            }
        }
    }

    private func album(_ id: String) -> PHAssetCollection {
        PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject!
    }
}
