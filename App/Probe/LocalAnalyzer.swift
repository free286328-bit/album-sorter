import AlbumCore
import AVFoundation
import ImageIO
import Photos

enum LocalAnalyzerError: Error {
    case assetMissing
    case unreadable
}

/// 사진 보관함의 자료를 기기 안에서 분석한다. 읽기만 하며 어떤 것도 외부로 보내지 않는다.
/// 원본이 iCloud에만 있으면 분석하는 동안 내려받는다.
struct LocalAnalyzer: AssetAnalyzer {
    private static let previewSize = 256

    static func assetToAnalyze(_ asset: PHAsset) -> AssetToAnalyze {
        AssetToAnalyze(
            id: asset.localIdentifier,
            version: AssetVersion(
                modifiedAt: asset.modificationDate, pixelWidth: asset.pixelWidth,
                pixelHeight: asset.pixelHeight, duration: asset.duration
            )
        )
    }

    func analyze(_ asset: AssetToAnalyze) async throws -> LocalAnalysis {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
            throw AnalysisError.unavailable("사진 접근 권한이 없습니다")
        }
        guard let item = PHAsset.fetchAssets(withLocalIdentifiers: [asset.id], options: nil).firstObject else {
            throw LocalAnalyzerError.assetMissing
        }
        do {
            return item.mediaType == .video ? try await analyzeVideo(item) : try await analyzePhoto(item)
        } catch where Self.isTemporary(error) {
            throw AnalysisError.unavailable("iCloud에서 원본을 받지 못했습니다")
        }
    }

    // MARK: 사진

    private func analyzePhoto(_ asset: PHAsset) async throws -> LocalAnalysis {
        let data = try await originalData(asset)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: Self.previewSize,
              ] as CFDictionary),
              let hash = Self.hash(preview)
        else { throw LocalAnalyzerError.unreadable }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let exif = properties?[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = properties?[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        return LocalAnalysis(
            metadata: CaptureMetadata(
                originalDate: exif?[kCGImagePropertyExifDateTimeOriginal] as? String,
                cameraModel: tiff?[kCGImagePropertyTIFFModel] as? String,
                libraryDate: Self.day(asset.creationDate)
            ),
            fingerprint: fingerprint(asset, hashes: [hash], duration: 0),
            keyTimes: []
        )
    }

    private func originalData(_ asset: PHAsset) async throws -> Data {
        let options = PHImageRequestOptions()
        options.version = .original
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        return try await withCheckedThrowingContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: info?[PHImageErrorKey] as? Error ?? LocalAnalyzerError.unreadable)
                }
            }
        }
    }

    // MARK: 영상

    private func analyzeVideo(_ asset: PHAsset) async throws -> LocalAnalysis {
        let video = try await originalVideo(asset)
        let duration = try await video.load(.duration).seconds
        let generator = AVAssetImageGenerator(asset: video)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: Self.previewSize, height: Self.previewSize)
        let tolerance = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        let times = FrameSampler.scanTimes(duration: duration)
        let scanned = try await frames(at: times, from: generator)
        let compared = try await frames(at: FrameSampler.fingerprintTimes(duration: duration), from: generator)
        guard !compared.isEmpty else { throw LocalAnalyzerError.unreadable }

        return LocalAnalysis(
            metadata: try await metadata(of: video, libraryDate: Self.day(asset.creationDate)),
            fingerprint: fingerprint(asset, hashes: compared.map(\.hash), duration: duration),
            keyTimes: FrameSampler.representatives(scanned.map(\.hash)).map { scanned[$0].time }
        )
    }

    /// 요청한 시각과 실제로 받은 장면의 시각은 조금 다를 수 있어 실제 시각을 함께 돌려준다.
    private func frames(
        at times: [Double], from generator: AVAssetImageGenerator
    ) async throws -> [(time: Double, hash: ImageHash)] {
        var result: [(time: Double, hash: ImageHash)] = []
        for time in times {
            try Task.checkCancellation()
            let frame = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
            guard let hash = Self.hash(frame.image) else { throw LocalAnalyzerError.unreadable }
            result.append((frame.actualTime.seconds, hash))
        }
        return result
    }

    private func originalVideo(_ asset: PHAsset) async throws -> AVAsset {
        let options = PHVideoRequestOptions()
        options.version = .original
        options.isNetworkAccessAllowed = true
        return try await withCheckedThrowingContinuation { continuation in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { video, _, info in
                if let video {
                    continuation.resume(returning: video)
                } else {
                    continuation.resume(throwing: info?[PHImageErrorKey] as? Error ?? LocalAnalyzerError.unreadable)
                }
            }
        }
    }

    private func metadata(of video: AVAsset, libraryDate: Day?) async throws -> CaptureMetadata {
        let items = try await video.load(.metadata)
        func text(_ identifiers: [AVMetadataIdentifier]) async throws -> String? {
            for identifier in identifiers {
                if let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier).first,
                   let value = try await item.load(.stringValue) {
                    return value
                }
            }
            return nil
        }
        return CaptureMetadata(
            originalDate: try await text([.quickTimeMetadataCreationDate, .quickTimeUserDataCreationDate]),
            cameraModel: try await text([.quickTimeMetadataModel, .quickTimeUserDataModel]),
            libraryDate: libraryDate
        )
    }

    // MARK: 공통

    private func fingerprint(_ asset: PHAsset, hashes: [ImageHash], duration: Double) -> VisualFingerprint {
        VisualFingerprint(hashes: hashes, pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight, duration: duration)
    }

    private static func day(_ date: Date?) -> Day? {
        guard let date else { return nil }
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return Day(parts.year!, parts.month!, parts.day!)
    }

    static func hash(_ image: CGImage) -> ImageHash? {
        var pixels = [UInt8](repeating: 0, count: ImageHash.width * ImageHash.height)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: ImageHash.width, height: ImageHash.height, bitsPerComponent: 8,
                bytesPerRow: ImageHash.width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: ImageHash.width, height: ImageHash.height))
            return true
        }
        return drawn ? ImageHash(gray: pixels) : nil
    }

    /// 자료의 잘못이 아니라 연결 문제인 오류. 이때는 실패로 기록하지 않고 나중에 이어서 한다.
    private static func isTemporary(_ error: Error) -> Bool {
        if let photos = error as? PHPhotosError {
            return photos.code == .networkAccessRequired || photos.code == .networkError
        }
        return [NSURLErrorDomain, "CKErrorDomain", "CloudPhotoLibraryErrorDomain"].contains((error as NSError).domain)
    }
}
