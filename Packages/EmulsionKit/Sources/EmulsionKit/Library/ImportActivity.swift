import Foundation
import Observation

/// Every import under way, run one at a time: several RAW files at once would fill memory. One count and one Cancel
/// cover Photos, Files and files opened from other apps.
@MainActor @Observable
public final class ImportActivity {
    /// Imported or failed so far, of `total`.
    public private(set) var finished = 0
    /// Zero when nothing is importing.
    public private(set) var total = 0
    /// Kept after the last import ends, until the next one starts.
    public private(set) var imported = 0
    public private(set) var isCanceling = false
    public var isActive: Bool { total > 0 }

    @ObservationIgnored private var batches: [Task<[PhotoImportError.Failure], Never>] = []
    @ObservationIgnored private var runningBatches = 0

    /// Stops after the photo under way, if that one can't stop at once. Photos already imported stay.
    public func cancel() {
        guard isActive else { return }
        isCanceling = true
        for batch in batches { batch.cancel() }
    }

    /// Imports each item in turn; one that fails doesn't stop the rest. Throws at the end if any failed.
    func run<Item: Sendable>(
        _ items: [Item], name: @escaping @Sendable (Item) -> String? = { _ in nil },
        importing: @escaping @MainActor (Item) async throws -> Void
    ) async throws {
        guard !items.isEmpty else { return }
        if !isActive { (finished, imported) = (0, 0) }
        total += items.count
        runningBatches += 1
        let batch = Task { [previous = batches.last] in
            _ = await previous?.value
            return await importEach(items, name: name, importing: importing)
        }
        batches.append(batch)
        let failures = await withTaskCancellationHandler {
            await batch.value
        } onCancel: {
            batch.cancel()
        }
        runningBatches -= 1
        if runningBatches == 0 {
            batches = []
            total = 0
            isCanceling = false
        }
        if !failures.isEmpty { throw PhotoImportError(failures: failures, total: items.count) }
    }

    private func importEach<Item: Sendable>(
        _ items: [Item], name: (Item) -> String?, importing: @MainActor (Item) async throws -> Void
    ) async -> [PhotoImportError.Failure] {
        var failures: [PhotoImportError.Failure] = []
        for item in items {
            if Task.isCancelled { break }
            do {
                try await importing(item)
                imported += 1
            } catch {
                if Task.isCancelled { break }
                failures.append(.init(fileName: name(item), reason: error.localizedDescription))
            }
            finished += 1
        }
        return failures
    }
}
