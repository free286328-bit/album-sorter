import AlbumCore
import AVFoundation
import ImageIO
import Photos
import Vision

enum LocalAnalyzerError: Error {
    case assetMissing
    case unreadable
    case timedOut
}

/// 사진 보관함의 자료를 기기 안에서 분석한다. 읽기만 하며 어떤 것도 외부로 보내지 않는다.
/// 원본이 iCloud에만 있으면 분석하는 동안 내려받는다.
struct LocalAnalyzer: AssetAnalyzer {
    private static let previewSize = 256
    /// 작은 자막과 워터마크를 읽을 수 있는 크기.
    private static let readingSize = 1600
    /// 자료 하나에 쓰는 최대 시간. 내려받기가 멈춘 자료 하나 때문에 전체가 멈추지 않게 한다.
    private static let timeLimit = Duration.seconds(300)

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
            return try await withThrowingTaskGroup(of: LocalAnalysis.self) { group in
                group.addTask { item.mediaType == .video ? try await analyzeVideo(item) : try await analyzePhoto(item) }
                group.addTask {
                    try await Task.sleep(for: Self.timeLimit)
                    throw LocalAnalyzerError.timedOut
                }
                defer { group.cancelAll() }
                return try await group.next()!
            }
        } catch where Self.isTemporary(error) {
            throw AnalysisError.unavailable("iCloud에서 원본을 받지 못했습니다")
        }
    }

    // MARK: 사진

    private func analyzePhoto(_ asset: PHAsset) async throws -> LocalAnalysis {
        let data = try await originalData(asset)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let preview = Self.thumbnail(source, size: Self.previewSize),
              let large = Self.thumbnail(source, size: Self.readingSize),
              let hash = Self.hash(preview)
        else { throw LocalAnalyzerError.unreadable }
        let scene = SceneReader.read(large)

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
            keyTimes: [],
            fileName: Self.fileName(asset),
            screenText: scene.text,
            features: [scene.feature].compactMap { $0 }
        )
    }

    private static func thumbnail(_ source: CGImageSource, size: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
        ] as CFDictionary)
    }

    private func originalData(_ asset: PHAsset) async throws -> Data {
        let options = PHImageRequestOptions()
        options.version = .original
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        return try await request { finish in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                finish(data, info)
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

        let keyTimes = FrameSampler.representatives(scanned.map(\.hash)).map { scanned[$0].time }
        generator.maximumSize = CGSize(width: Self.readingSize, height: Self.readingSize)
        var text: [String] = []
        var features: [SceneFeature] = []
        for time in keyTimes {
            try Task.checkCancellation()
            let frame = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
            let scene = SceneReader.read(frame.image)
            text += scene.text.filter { !text.contains($0) }
            if let feature = scene.feature { features.append(feature) }
        }

        return LocalAnalysis(
            metadata: try await metadata(of: video, libraryDate: Self.day(asset.creationDate)),
            fingerprint: fingerprint(asset, hashes: compared.map(\.hash), duration: duration),
            keyTimes: keyTimes,
            fileName: Self.fileName(asset),
            screenText: text,
            features: features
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
        return try await request { finish in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { video, _, info in
                finish(video, info)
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

    /// 사진 보관함에 요청하고, 취소되면 요청도 취소한 뒤 바로 돌아온다.
    private func request<Value>(
        _ start: (_ finish: @escaping (Value?, [AnyHashable: Any]?) -> Void) -> PHImageRequestID
    ) async throws -> Value {
        let pending = PendingRequest<Value>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending.begin(continuation)
                let id = start { value, info in
                    pending.finish(value.map(Result.success)
                        ?? .failure(info?[PHImageErrorKey] as? Error ?? LocalAnalyzerError.unreadable))
                }
                pending.started(id)
            }
        } onCancel: {
            pending.cancel()
        }
    }

    private static func fileName(_ asset: PHAsset) -> String? {
        let resources = PHAssetResource.assetResources(for: asset)
        return (resources.first { $0.type == .photo || $0.type == .video } ?? resources.first)?.originalFilename
    }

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

/// 응답과 취소 중 먼저 온 것 하나만 전달한다.
private final class PendingRequest<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    private var requestID: PHImageRequestID?
    private var isCancelled = false

    func begin(_ continuation: CheckedContinuation<Value, Error>) {
        lock.withLock { self.continuation = continuation }
    }

    func started(_ id: PHImageRequestID) {
        let cancelled = lock.withLock {
            requestID = id
            return isCancelled
        }
        if cancelled { cancel() }
    }

    func finish(_ result: Result<Value, Error>) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(with: result)
    }

    func cancel() {
        let id = lock.withLock {
            isCancelled = true
            return requestID
        }
        if let id { PHImageManager.default().cancelImageRequest(id) }
        finish(.failure(CancellationError()))
    }
}
