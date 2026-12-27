import AlbumCore
import Photos
import UIKit

/// 점검 앱이 순서를 바꿀 수 있는 유일한 앨범. 번호가 적힌 그림을 새로 만들어 담으며 기존 사진은 쓰지 않는다.
enum TestAlbum {
    static let titlePrefix = "앨범정리 테스트"

    static func isWritable(_ state: AlbumState) -> Bool {
        state.title.hasPrefix(titlePrefix)
    }

    static func create(title: String = titlePrefix, count: Int) async throws -> String {
        var albumID = ""
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
            albumID = request.placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let album = PHAssetCollection
            .fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject
        else { throw PhotoKitError.albumNotFound }

        for start in stride(from: 1, through: count, by: 50) {
            try await PHPhotoLibrary.shared().performChanges {
                let placeholders = (start...min(start + 49, count)).compactMap { number in
                    PHAssetChangeRequest.creationRequestForAsset(from: card(number)).placeholderForCreatedAsset
                }
                PHAssetCollectionChangeRequest(for: album)?.addAssets(placeholders as NSArray)
            }
        }
        return albumID
    }

    private static func card(_ number: Int) -> UIImage {
        let size = CGSize(width: 300, height: 300)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.12, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let text = "\(number)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 110, weight: .semibold),
                .foregroundColor: UIColor.white,
            ]
            let bounds = text.size(withAttributes: attributes)
            text.draw(
                at: CGPoint(x: (size.width - bounds.width) / 2, y: (size.height - bounds.height) / 2),
                withAttributes: attributes
            )
        }
    }
}
