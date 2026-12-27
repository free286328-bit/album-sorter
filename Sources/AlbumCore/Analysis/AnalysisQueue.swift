public struct AssetToAnalyze: Hashable, Sendable {
    public let id: AssetID
    public let version: AssetVersion
    public init(id: AssetID, version: AssetVersion) {
        self.id = id
        self.version = version
    }
}

public enum AnalysisError: Error, Equatable {
    /// 네트워크나 권한처럼 자료의 잘못이 아닌 문제. 실패로 기록하지 않고 작업 전체를 멈춘다.
    case unavailable(String)
}

public protocol AssetAnalyzer: Sendable {
    func analyze(_ asset: AssetToAnalyze) async throws -> LocalAnalysis
}

public struct AnalysisSummary: Equatable, Sendable {
    public var analyzed = 0
    public var skipped = 0
    public var failed: [AssetID] = []
    /// 도중에 멈춘 이유. nil이면 끝까지 처리했다.
    public var stopped: String?
}

/// 아직 분석하지 않은 자료만 하나씩 처리한다. 하나가 끝날 때마다 저장하므로 언제 멈춰도 이어서 할 수 있다.
public struct AnalysisQueue: Sendable {
    public static let maximumAttempts = 3

    private let store: AnalysisStore
    private let analyzer: any AssetAnalyzer

    public init(store: AnalysisStore, analyzer: any AssetAnalyzer) {
        self.store = store
        self.analyzer = analyzer
    }

    /// - Parameter retryFailed: 이미 여러 번 실패한 자료도 다시 시도한다.
    public func run(
        _ assets: [AssetToAnalyze],
        retryFailed: Bool = false,
        progress: @Sendable (_ finished: Int, _ total: Int) -> Void = { _, _ in }
    ) async throws -> AnalysisSummary {
        var summary = AnalysisSummary()
        let known = await store.analyses
        var pending: [(asset: AssetToAnalyze, attempts: Int)] = []
        for asset in assets {
            guard let entry = known[asset.id], entry.version == asset.version,
                  entry.method == AnalysisEntry.currentMethod
            else {
                pending.append((asset, 0))
                continue
            }
            if entry.result != nil {
                summary.skipped += 1
            } else if entry.attempts < Self.maximumAttempts || retryFailed {
                pending.append((asset, entry.attempts))
            } else {
                summary.failed.append(asset.id)
            }
        }

        for (index, item) in pending.enumerated() {
            if Task.isCancelled {
                summary.stopped = "취소됨"
                break
            }
            do {
                let result = try await analyzer.analyze(item.asset)
                try await store.save(entry(item.asset, result: result, failure: nil, attempts: item.attempts + 1))
                summary.analyzed += 1
            } catch AnalysisError.unavailable(let reason) {
                summary.stopped = reason
                break
            } catch is CancellationError {
                summary.stopped = "취소됨"
                break
            } catch let error as StoreError {
                throw error
            } catch {
                try await store.save(entry(item.asset, result: nil, failure: "\(error)", attempts: item.attempts + 1))
                summary.failed.append(item.asset.id)
            }
            progress(index + 1, pending.count)
        }
        return summary
    }

    private func entry(_ asset: AssetToAnalyze, result: LocalAnalysis?, failure: String?, attempts: Int) -> AnalysisEntry {
        AnalysisEntry(assetID: asset.id, version: asset.version, result: result, failure: failure, attempts: attempts)
    }
}
