import Foundation

/// 자료가 편집되었는지 알아내기 위한 값. 이 값이 같으면 다시 분석하지 않는다.
public struct AssetVersion: Hashable, Codable, Sendable {
    public let modifiedAt: Date?
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let duration: Double

    public init(modifiedAt: Date?, pixelWidth: Int, pixelHeight: Int, duration: Double) {
        self.modifiedAt = modifiedAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.duration = duration
    }
}

/// 기기 안에서 한 분석의 결과. 사진이나 장면 그림은 담지 않는다.
public struct LocalAnalysis: Hashable, Codable, Sendable {
    public let metadata: CaptureMetadata
    public let fingerprint: VisualFingerprint
    /// 영상에서 자세히 볼 대표 장면의 시각(초).
    public let keyTimes: [Double]
    public let fileName: String?
    /// 화면에서 읽은 글자. 기기 안에만 저장한다.
    public let screenText: [String]
    /// 사진은 하나, 영상은 대표 장면마다 하나. 기기가 계산하지 못하면 비어 있다.
    public let features: [SceneFeature]

    public init(
        metadata: CaptureMetadata, fingerprint: VisualFingerprint, keyTimes: [Double],
        fileName: String? = nil, screenText: [String] = [], features: [SceneFeature] = []
    ) {
        self.metadata = metadata
        self.fingerprint = fingerprint
        self.keyTimes = keyTimes
        self.fileName = fileName
        self.screenText = screenText
        self.features = features
    }

    /// 원본 촬영 정보가 있으면 글자에서 찾은 날짜는 쓰지 않는다. 포스터나 게시물의 날짜일 수 있기 때문이다.
    public func evidence(today: Day) -> [Evidence] {
        var result = metadata.evidence
        if result.contains(where: { $0.kind == .originalCapture }) { return result }
        // 저장한 날보다 늦은 날짜는 촬영일일 수 없다.
        let today = min(today, metadata.libraryDate ?? today)
        if let fileName, let day = PostedDate.day(fileName: fileName, upTo: today) {
            result.append(Evidence(kind: .posted, range: DayRange(on: day), note: "트위터에 올라온 날"))
        } else if let fileName, let day = only(DateText.days(in: fileName, upTo: today)) {
            let saved = DateText.isNamedWhenSaved(fileName)
            result.append(Evidence(
                kind: saved ? .file : .fileName, range: DayRange(on: day),
                note: saved ? "저장한 날로 붙은 파일 이름" : "파일 이름의 날짜"
            ))
        }
        let written = screenText.reduce(into: Set<Day>()) { $0.formUnion(DateText.days(in: $1, upTo: today)) }
        if let day = only(written) {
            result.append(Evidence(kind: .onScreenText, range: DayRange(on: day), note: "화면에 적힌 날짜"))
        }
        return result
    }

    /// 날짜가 여럿이면 어느 것이 촬영일인지 알 수 없다.
    private func only(_ days: Set<Day>) -> Day? { days.count == 1 ? days.first : nil }
}

public struct AnalysisEntry: Hashable, Codable, Sendable {
    /// 분석 방법이 바뀌면 올린다. 이전 방법으로 만든 결과는 다시 분석한다.
    public static let currentMethod = 2

    public let assetID: AssetID
    public let version: AssetVersion
    public let method: Int
    public let result: LocalAnalysis?
    public let failure: String?
    public let attempts: Int

    init(assetID: AssetID, version: AssetVersion, result: LocalAnalysis?, failure: String?, attempts: Int) {
        self.assetID = assetID
        self.version = version
        method = Self.currentMethod
        self.result = result
        self.failure = failure
        self.attempts = attempts
    }
}

/// 분석 결과와 사용자가 알려 준 내용을 한 줄씩 덧붙이는 파일.
/// 쓰는 도중 앱이 종료되면 마지막 줄만 버려지고 앞의 기록은 남는다.
public actor AnalysisStore {
    private enum Line: Codable {
        case analysis(AnalysisEntry)
        case user(TimingRecord)
        case review([TimingRecord])
        case precedence(Precedence)
    }

    private struct Header: Codable {
        let schema: Int
    }

    private static let schema = 1

    private let url: URL
    private var handle: FileHandle
    private var lineCount = 0
    /// 읽지 못해 건너뛴 줄의 수. 0이 아니면 원래 파일을 `.damaged`로 남겨 둔다.
    public private(set) var damagedLines = 0
    public private(set) var analyses: [AssetID: AnalysisEntry] = [:]
    /// 사용자가 고친 시기, 행사, 촬영 묶음. 다시 분석해도 지워지지 않는다.
    public private(set) var userRecords: [AssetID: TimingRecord] = [:]
    public private(set) var precedences: [Precedence] = []

    public init(url: URL) throws {
        self.url = url
        let files = FileManager.default
        if !files.fileExists(atPath: url.path) {
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.line(Header(schema: Self.schema)).write(to: url, options: .atomic)
        }
        let data = try Data(contentsOf: url)
        let complete = data.lastIndex(of: 0x0A).map { data[...$0] } ?? Data()
        var lines = complete.split(separator: 0x0A)
        guard let first = lines.first, let header = try? JSONDecoder().decode(Header.self, from: Data(first)) else {
            throw StoreError.corrupted
        }
        guard header.schema == Self.schema else { throw StoreError.unsupportedSchema(header.schema) }
        lines.removeFirst()

        let decoder = JSONDecoder()
        for line in lines {
            lineCount += 1
            switch try? decoder.decode(Line.self, from: Data(line)) {
            case .analysis(let entry): analyses[entry.assetID] = entry
            case .review(let records): for record in records { userRecords[record.assetID] = record }
            case .user(let record): userRecords[record.assetID] = record
            case .precedence(let value): precedences.append(value)
            case nil: damagedLines += 1
            }
        }
        if damagedLines > 0 {
            try data.write(to: url.appendingPathExtension("damaged"), options: .atomic)
        }
        handle = try FileHandle(forWritingTo: url)
        // 쓰다 만 줄을 잘라내지 않으면 다음 기록이 그 뒤에 붙어 함께 깨진다.
        try handle.truncate(atOffset: UInt64(complete.count))
        try handle.seekToEnd()
    }

    public func save(_ entry: AnalysisEntry) throws {
        try append(.analysis(entry))
        analyses[entry.assetID] = entry
        try compactIfNeeded()
    }

    public func saveReview(_ records: [TimingRecord]) throws {
        guard !records.isEmpty else { return }
        try append(.review(records))
        for row in records { userRecords[row.assetID] = row }
    }

    public func save(user record: TimingRecord) throws {
        try append(.user(record))
        userRecords[record.assetID] = record
    }

    public func save(_ precedence: Precedence) throws {
        guard !precedences.contains(precedence) else { return }
        // 반대로 알려 주면 이전 내용을 대신한다.
        let reversed = Precedence(earlier: precedence.later, later: precedence.earlier)
        let updated = precedences.filter { $0 != reversed } + [precedence]
        if updated.count == precedences.count {
            precedences = updated
            try compact()
        } else {
            try append(.precedence(precedence))
            precedences = updated
        }
    }

    /// 정렬에 쓸 기록. 기기에서 읽은 근거에 사용자가 알려 준 내용을 더한다.
    public func timingRecords(for order: [AssetID], today: Day, reference: ReferenceBook? = nil) -> [TimingRecord] {
        order.map { id in
            var record = userRecords[id] ?? TimingRecord(assetID: id)
            if let result = analyses[id]?.result {
                record.evidence += result.evidence(today: today)
                record.evidence += reference?.evidence(result.screenText) ?? []
            }
            return record
        }
    }

    private func append(_ line: Line) throws {
        let data = try Self.line(line)
        let end = try handle.offset()
        do {
            try handle.write(contentsOf: data)
            try handle.synchronize()
        } catch {
            // 저장 공간 부족 등으로 일부만 쓰였으면 되돌려 다음 기록이 깨지지 않게 한다.
            try? handle.truncate(atOffset: end)
            throw error
        }
        lineCount += 1
    }

    /// 같은 자료의 옛 기록이 쌓이면 최신 내용만 새 파일로 옮긴다.
    private func compactIfNeeded() throws {
        let live = analyses.count + userRecords.count + precedences.count
        if lineCount > 1000, lineCount > live * 2 { try compact() }
    }

    private func compact() throws {
        var data = try Self.line(Header(schema: Self.schema))
        let lines = analyses.values.sorted { $0.assetID < $1.assetID }.map(Line.analysis)
            + userRecords.values.sorted { $0.assetID < $1.assetID }.map(Line.user)
            + precedences.map(Line.precedence)
        for line in lines { data += try Self.line(line) }
        try data.write(to: url, options: .atomic)
        let replacement = try FileHandle(forWritingTo: url)
        try replacement.seekToEnd()
        try handle.close()
        handle = replacement
        lineCount = lines.count
    }

    private static func line(_ value: some Encodable) throws -> Data {
        try JSONEncoder().encode(value) + [0x0A]
    }
}
