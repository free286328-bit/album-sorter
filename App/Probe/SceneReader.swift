import AlbumCore
import Vision

/// 그림 한 장에서 글자를 읽고 장면의 특징을 계산한다. 모두 기기 안에서 처리하며 얼굴로 누구인지 알아내지 않는다.
enum SceneReader {
    private static let maximumLines = 30

    /// 계산하지 못한 항목은 비워 둔다. 하나가 안 되어도 나머지 근거는 쓸 수 있다.
    static func read(_ image: CGImage) -> (text: [String], feature: SceneFeature?) {
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.recognitionLanguages = ["ko-KR", "en-US"]
        // 날짜와 이름을 비슷한 낱말로 고치지 않게 한다.
        text.usesLanguageCorrection = false
        text.minimumTextHeight = 0.01
        let people = VNDetectHumanRectanglesRequest()
        people.upperBodyOnly = false
        perform([text], on: image)
        perform([people], on: image)

        let lines = (text.results ?? []).compactMap { $0.topCandidates(1).first }
            .filter { $0.confidence >= 0.3 }.prefix(maximumLines).map(\.string)
        guard let whole = vector(image, area: nil) else { return (Array(lines), nil) }
        let largest = (people.results ?? []).map(\.boundingBox).max { $0.width * $0.height < $1.width * $1.height }
        let person = largest.flatMap { vector(image, area: $0.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))) }
        return (Array(lines), SceneFeature(whole: whole, person: person))
    }

    private static func vector(_ image: CGImage, area: CGRect?) -> FeatureVector? {
        let request = VNGenerateImageFeaturePrintRequest()
        request.imageCropAndScaleOption = .scaleFill
        if let area {
            // 너무 작은 사람은 의상을 구별할 수 없다.
            guard area.width * area.height >= 0.02 else { return nil }
            request.regionOfInterest = area
        }
        perform([request], on: image)
        guard let print = request.results?.first, print.elementType == .float else { return nil }
        return FeatureVector(print.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) })
    }

    private static func perform(_ requests: [VNRequest], on image: CGImage) {
        #if targetEnvironment(simulator)
        // 가상 아이폰에는 이 계산에 쓰는 전용 칩이 없다.
        for request in requests {
            guard let stages = try? request.supportedComputeStageDevices else { continue }
            for (stage, devices) in stages {
                if let cpu = devices.first(where: { if case .cpu = $0 { true } else { false } }) {
                    request.setComputeDevice(cpu, for: stage)
                }
            }
        }
        #endif
        do {
            try VNImageRequestHandler(cgImage: image).perform(requests)
        } catch {
            print("장면 분석 실패: \(error)")
        }
    }
}
