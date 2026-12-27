import Foundation

/// 앨범 순서 백업. 사진 파일은 담지 않고 식별자의 순서만 담는다.
public struct OrderSnapshot: Codable, Equatable, Sendable {
    public static let currentSchema = 1

    public let schema: Int
    public let id: UUID
    public let albumID: String
    public let albumTitle: String
    public let createdAt: Date
    public let order: [AssetID]
    /// `order`와 같은 순서의 iCloud 식별자. 기기를 바꾸면 `order`의 식별자가 달라지므로 함께 보관한다.
    public let cloudOrder: [String?]
    public let checksum: String

    public init(albumID: String, albumTitle: String, order: [AssetID], cloudOrder: [String?], createdAt: Date = Date()) {
        schema = Self.currentSchema
        id = UUID()
        self.albumID = albumID
        self.albumTitle = albumTitle
        // 저장 형식(ISO 8601)이 초 단위라 메모리의 값도 맞춰 둔다.
        self.createdAt = Date(timeIntervalSince1970: createdAt.timeIntervalSince1970.rounded(.down))
        self.order = order
        self.cloudOrder = cloudOrder
        checksum = Self.checksum(albumID: albumID, order: order, cloudOrder: cloudOrder)
    }

    public var isIntact: Bool {
        checksum == Self.checksum(albumID: albumID, order: order, cloudOrder: cloudOrder)
    }

    /// FNV-1a. 파일 손상을 알아채는 용도이며 위조 방지용이 아니다.
    private static func checksum(albumID: String, order: [AssetID], cloudOrder: [String?]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for field in [albumID] + order + cloudOrder.map({ $0 ?? "-" }) {
            for byte in Array(field.utf8) + [0] {
                hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
            }
        }
        return String(hash, radix: 16)
    }
}

/// 적용 도중 앱이 종료되었는지 다음 실행 때 알아내기 위한 기록.
public struct PendingReorder: Codable, Equatable, Sendable {
    public let albumID: String
    public let snapshotID: UUID
    public let before: [AssetID]
    public let target: [AssetID]
}

public enum StoreError: Error, Equatable {
    case notFound
    case corrupted
    case unsupportedSchema(Int)
}

public protocol OrderStore: Sendable {
    func save(_ snapshot: OrderSnapshot) throws
    func snapshot(id: UUID) throws -> OrderSnapshot
    func snapshots(albumID: String) throws -> [OrderSnapshot]
    func savePending(_ pending: PendingReorder) throws
    func pending() throws -> PendingReorder?
    func clearPending() throws
}

public struct FileOrderStore: OrderStore {
    private let directory: URL
    private var pendingURL: URL { directory.appendingPathComponent("pending.json") }

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// 저장한 파일을 다시 읽어 같은지 확인한 뒤에만 성공으로 처리한다.
    public func save(_ snapshot: OrderSnapshot) throws {
        try write(snapshot, to: url(for: snapshot.id))
        guard try self.snapshot(id: snapshot.id) == snapshot else { throw StoreError.corrupted }
    }

    public func snapshot(id: UUID) throws -> OrderSnapshot {
        try read(url(for: id))
    }

    /// 최신순. 손상된 파일은 건너뛰어 나머지 백업을 계속 쓸 수 있게 한다.
    public func snapshots(albumID: String) throws -> [OrderSnapshot] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("order-") }
            .compactMap { try? read($0) }
            .filter { $0.albumID == albumID }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public func savePending(_ pending: PendingReorder) throws {
        try write(pending, to: pendingURL)
    }

    public func pending() throws -> PendingReorder? {
        guard FileManager.default.fileExists(atPath: pendingURL.path) else { return nil }
        do {
            return try JSONDecoder().decode(PendingReorder.self, from: Data(contentsOf: pendingURL))
        } catch is DecodingError {
            throw StoreError.corrupted
        }
    }

    public func clearPending() throws {
        guard FileManager.default.fileExists(atPath: pendingURL.path) else { return }
        try FileManager.default.removeItem(at: pendingURL)
    }

    private func url(for id: UUID) -> URL {
        directory.appendingPathComponent("order-\(id.uuidString).json")
    }

    private func write(_ value: some Encodable, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }

    private func read(_ url: URL) throws -> OrderSnapshot {
        guard FileManager.default.fileExists(atPath: url.path) else { throw StoreError.notFound }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let snapshot: OrderSnapshot
        do {
            snapshot = try decoder.decode(OrderSnapshot.self, from: Data(contentsOf: url))
        } catch is DecodingError {
            throw StoreError.corrupted
        }
        guard snapshot.schema == OrderSnapshot.currentSchema else {
            throw StoreError.unsupportedSchema(snapshot.schema)
        }
        guard snapshot.isIntact else { throw StoreError.corrupted }
        return snapshot
    }
}
