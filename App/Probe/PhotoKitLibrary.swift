import AlbumCore
import Photos

enum PhotoKitError: Error {
    case albumNotFound
    case changedBeforeApply
    case changeRequestUnavailable
    case notAuthorized
}

/// AlbumLibrary의 실제 구현. 앨범 안의 위치만 바꾸며, 사진을 삭제하거나 편집하는 요청은 만들지 않는다.
struct PhotoKitLibrary: AlbumLibrary {
    func state(albumID: String) async throws -> AlbumState {
        let album = try fetchAlbum(albumID)
        return AlbumState(
            id: albumID,
            title: album.localizedTitle ?? "",
            canRearrange: album.canPerform(.rearrangeContent),
            order: identifiers(fetchAssets(in: album))
        )
    }

    func cloudIDs(for order: [AssetID]) async -> [String?] {
        let mappings = PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: order)
        return order.map { id in
            guard case .success(let cloudID)? = mappings[id] else { return nil }
            return cloudID.stringValue
        }
    }

    func apply(_ moves: [Move], albumID: String, expected: [AssetID]) async throws {
        let album = try fetchAlbum(albumID)
        let assets = fetchAssets(in: album)
        guard identifiers(assets) == expected else { throw PhotoKitError.changedBeforeApply }
        var requested = false
        try await PHPhotoLibrary.shared().performChanges {
            guard let request = PHAssetCollectionChangeRequest(for: album, assets: assets) else { return }
            for move in moves {
                request.moveAssets(at: IndexSet(integer: move.from), to: move.to)
            }
            requested = true
        }
        guard requested else { throw PhotoKitError.changeRequestUnavailable }
    }

    func isComplete(albumID: String, expected: [AssetID]) throws -> Bool {
        let album = try fetchAlbum(albumID)
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        options.includeAllBurstAssets = true
        return album.assetCollectionType == .album && album.assetCollectionSubtype == .albumRegular
            && identifiers(PHAsset.fetchAssets(in: album, options: options)) == expected
    }

    func albums() -> [PHAssetCollection] {
        let result = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        return result.objects(at: IndexSet(integersIn: 0..<result.count))
    }

    func assets(albumID: String) throws -> [PHAsset] {
        let result = fetchAssets(in: try fetchAlbum(albumID))
        return result.objects(at: IndexSet(integersIn: 0..<result.count))
    }

    private func fetchAlbum(_ id: String) throws -> PHAssetCollection {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
            throw PhotoKitError.notAuthorized
        }
        guard let album = PHAssetCollection
            .fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
        else { throw PhotoKitError.albumNotFound }
        return album
    }

    /// 정렬 조건을 주지 않는다. 이때 앨범의 사용자 지정 순서가 나오는지는 문서에 명시되어 있지 않아 테스트로 확인한다.
    private func fetchAssets(in album: PHAssetCollection) -> PHFetchResult<PHAsset> {
        PHAsset.fetchAssets(in: album, options: nil)
    }

    private func identifiers(_ result: PHFetchResult<PHAsset>) -> [AssetID] {
        (0..<result.count).map { result.object(at: $0).localIdentifier }
    }
}
