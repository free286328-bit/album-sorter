import AlbumCore
import AVFoundation
import ImageIO
import Photos
import UniformTypeIdentifiers
import XCTest
@testable import Probe

/// 직접 만든 무늬 사진과 영상을 시뮬레이터의 사진 보관함에 넣고 분석한다.
final class LocalAnalyzerTests: XCTestCase {
    override func setUpWithError() throws {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
            throw PhotoKitError.notAuthorized
        }
    }

    func testPhotos() async throws {
        let original = try await add(photo: jpeg(scene: 1, width: 1200, height: 900, date: "2024:05:01 19:30:00", camera: "Test Camera"))
        let copy = try await add(photo: jpeg(scene: 1, width: 600, height: 450, date: nil, camera: nil, quality: 0.5))
        let other = try await add(photo: jpeg(scene: 2, width: 1200, height: 900, date: "2024:05:01 19:30:00", camera: nil))
        let results = try await analyze([original, copy, other])

        XCTAssertEqual(results[original]?.metadata.evidence.first?.kind, .originalCapture)
        XCTAssertEqual(results[original]?.metadata.evidence.first?.range, DayRange(on: Day(2024, 5, 1)!))
        XCTAssertEqual(results[copy]?.metadata.evidence.map(\.kind), [.file])
        XCTAssertEqual(results[other]?.metadata.evidence.map(\.kind), [.file, .file])
        let groups = DuplicateFinder.groups([original, copy, other].map { (id: $0, fingerprint: results[$0]!.fingerprint) })
        XCTAssertEqual(groups.map(\.items), [[original, copy]])
    }

    func testVideos() async throws {
        let original = try await add(video: movie(scenes: [1, 2, 3], width: 1280, height: 720, camera: "Test Camera"))
        let copy = try await add(video: movie(scenes: [1, 2, 3], width: 640, height: 360, camera: nil))
        let other = try await add(video: movie(scenes: [1, 4, 3], width: 1280, height: 720, camera: nil))
        let results = try await analyze([original, copy, other])

        let times = try XCTUnwrap(results[original]?.keyTimes)
        XCTAssertEqual(times.map { Int($0 / 2) }, [0, 1, 2], "장면마다 하나씩 골라야 한다: \(times)")
        XCTAssertEqual(results[original]?.metadata.evidence.first?.kind, .originalCapture)
        XCTAssertEqual(results[original]?.metadata.evidence.first?.range, DayRange(on: Day(2024, 5, 1)!))
        XCTAssertFalse(results[copy]!.metadata.evidence.contains { $0.kind == .originalCapture })
        let groups = DuplicateFinder.groups([original, copy, other].map { (id: $0, fingerprint: results[$0]!.fingerprint) })
        XCTAssertEqual(groups.map(\.items), [[original, copy]])
    }

    func testReadsWrittenDatesAndFileName() async throws {
        let id = try await add(photo: card("2024.05.01 SAMPLE"), named: "230415_card.jpg")
        let result = try await analyze([id])[id]!
        XCTAssertEqual(result.fileName, "230415_card.jpg")
        XCTAssertTrue(result.screenText.contains { $0.contains("2024.05.01") }, "읽은 글자: \(result.screenText)")
        let evidence = result.evidence(today: Day(2030, 1, 1)!)
        XCTAssertTrue(evidence.contains { $0.kind == .onScreenText && $0.range == DayRange(on: Day(2024, 5, 1)!) })
        XCTAssertTrue(evidence.contains { $0.kind == .fileName && $0.range == DayRange(on: Day(2023, 4, 15)!) })
    }

    func testGroupsSimilarScenes() async throws {
        let first = try await add(photo: jpeg(scene: 1, width: 1200, height: 900, date: nil, camera: nil))
        let similar = try await add(photo: jpeg(scene: 1, width: 640, height: 480, date: nil, camera: nil, quality: 0.4))
        let other = try await add(photo: card("OTHER"))
        let results = try await analyze([first, similar, other])
        let items = [first, similar, other].map { (id: $0, features: results[$0]!.features) }
        XCTAssertTrue(items.allSatisfy { $0.features.count == 1 }, "장면 특징을 계산하지 못했다")
        let distances = SceneGrouper.sortedDistances(items.map(\.features))
        print("장면 거리: \(distances)")
        let limit = SceneGrouper.limit(distances, fraction: AnalysisModel.Grouping.normal.rawValue)
        let groups = SceneGrouper.groups(items, maximumDistance: limit)
        XCTAssertEqual(groups.map(\.items), [[first, similar], [other]])
    }

    func testSecondRunAnalyzesNothing() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).jsonl")
        let id = try await add(photo: jpeg(scene: 5, width: 300, height: 300, date: nil, camera: nil))
        let asset = LocalAnalyzer.assetToAnalyze(PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject!)
        let missing = AssetToAnalyze(id: "missing", version: asset.version)
        let first = try await AnalysisQueue(store: AnalysisStore(url: url), analyzer: LocalAnalyzer()).run([asset, missing])
        XCTAssertEqual(first.analyzed, 1)
        XCTAssertEqual(first.failed, ["missing"])
        let second = try await AnalysisQueue(store: AnalysisStore(url: url), analyzer: LocalAnalyzer()).run([asset])
        XCTAssertEqual(second.analyzed, 0)
        XCTAssertEqual(second.skipped, 1)
    }

    // MARK: 준비

    private func analyze(_ ids: [String]) async throws -> [String: LocalAnalysis] {
        var results: [String: LocalAnalysis] = [:]
        for id in ids {
            let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject!
            results[id] = try await LocalAnalyzer().analyze(LocalAnalyzer.assetToAnalyze(asset))
        }
        return results
    }

    private func add(photo data: Data, named name: String? = nil) async throws -> String {
        let options = PHAssetResourceCreationOptions()
        options.originalFilename = name
        return try await add { $0.addResource(with: .photo, data: data, options: options) }
    }

    /// 밝은 바탕에 글자를 쓴 그림.
    private func card(_ text: String) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 900, height: 600)).jpegData(withCompressionQuality: 0.9) { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
            (text as NSString).draw(at: CGPoint(x: 60, y: 250), withAttributes: [.font: UIFont.systemFont(ofSize: 64)])
        }
    }

    private func add(video url: URL) async throws -> String {
        try await add { $0.addResource(with: .video, fileURL: url, options: nil) }
    }

    private func add(_ fill: @escaping (PHAssetCreationRequest) -> Void) async throws -> String {
        var id = ""
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            fill(request)
            id = request.placeholderForCreatedAsset!.localIdentifier
        }
        return id
    }

    /// 장면 번호마다 다른 격자무늬를 그린다.
    private func draw(scene: Int, in context: CGContext, width: Int, height: Int) {
        var state = UInt64(scene) &* 0x9E37_79B9_7F4A_7C15
        for row in 0..<8 {
            for column in 0..<9 {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                context.setFillColor(gray: CGFloat((state >> 33) % 256) / 255, alpha: 1)
                context.fill(CGRect(
                    x: CGFloat(column * width) / 9, y: CGFloat(row * height) / 8,
                    width: CGFloat(width) / 9 + 1, height: CGFloat(height) / 8 + 1
                ))
            }
        }
    }

    private func jpeg(
        scene: Int, width: Int, height: Int, date: String?, camera: String?, quality: Double = 0.9
    ) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        draw(scene: scene, in: context, width: width, height: height)
        var properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        if let date { properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: date] }
        if let camera { properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFModel: camera] }
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// 장면마다 2초, 초당 10장인 영상.
    private func movie(scenes: [Int], width: Int, height: Int, camera: String?) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        if let camera {
            writer.metadata = [
                (AVMetadataIdentifier.quickTimeMetadataModel, camera),
                (.quickTimeMetadataCreationDate, "2024-05-01T19:30:00+0900"),
            ].map { identifier, value in
                let item = AVMutableMetadataItem()
                item.identifier = identifier
                item.dataType = kCMMetadataBaseDataType_UTF8 as String
                item.value = value as NSString
                return item
            }
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<(scenes.count * 20) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(10)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            let context = try XCTUnwrap(CGContext(
                data: CVPixelBufferGetBaseAddress(pixels), width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ))
            draw(scene: scenes[frame / 20], in: context, width: width, height: height)
            CVPixelBufferUnlockBaseAddress(pixels, [])
            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }
}
