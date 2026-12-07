import Darwin

/// The process's physical footprint (`phys_footprint`), as Xcode's memory gauge and the system's memory limits count
/// it, on iOS and macOS. For the lab build's measurements (MOV-179) and the render probes.
public enum MemoryProbe {
    /// Footprint samples while an operation runs: every 50 ms, a twentieth of a typical 48 MP export.
    public static let defaultInterval = Duration.milliseconds(50)

    /// Bytes now; 0 if the kernel doesn't answer.
    public static func footprintBytes() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        // Safe: `task_info` writes at most `count` integers into `info`, which is exactly that large.
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    /// Runs `operation`, sampling the footprint every `interval`, and returns its result, the largest footprint seen
    /// (at least the baseline) and the footprint before it started.
    public static func peak<Result>(
        interval: Duration = defaultInterval, isolation: isolated (any Actor)? = #isolation, during operation: () async throws -> Result
    ) async rethrows -> (result: Result, peakBytes: Int, baselineBytes: Int) {
        let baseline = footprintBytes()
        let sampler = Sampler(interval: interval, baseline: baseline)
        let result: Result
        do {
            result = try await operation()
        } catch {
            _ = await sampler.stop()
            throw error
        }
        return (result, await sampler.stop(), baseline)
    }

    /// The largest footprint seen every `interval` until `stop`.
    final class Sampler: Sendable {
        private let task: Task<Int, Never>

        init(interval: Duration, baseline: Int = MemoryProbe.footprintBytes()) {
            // Detached: the measured operation may occupy the caller's actor, which the sampler must not wait for.
            task = Task.detached {
                var peak = baseline
                while !Task.isCancelled {
                    peak = max(peak, MemoryProbe.footprintBytes())
                    try? await Task.sleep(for: interval)
                }
                return max(peak, MemoryProbe.footprintBytes())
            }
        }

        func stop() async -> Int {
            task.cancel()
            return await task.value
        }
    }
}
