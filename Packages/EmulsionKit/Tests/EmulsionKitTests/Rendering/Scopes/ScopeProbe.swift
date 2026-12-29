import Foundation
import Testing

@testable import EmulsionKit

/// Scope timings at the largest editor preview: `EMULSION_PERF=1 swift test -c release -Xswiftc -enable-testing --filter ScopeProbe`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EMULSION_PERF"] != nil)) struct ScopeProbe {
    @Test func timesEachScopeAtPreviewSize() async throws {
        let meter = ScopeMeter()
        let long = Int(RenderService.maxPreviewDimension)
        let frame = try ScopeChart.image(width: long, height: long * 3 / 4) { x, y in
            (UInt8(x * 255 / long), UInt8((x ^ y) & 255), UInt8((x * 7 + y * 13) & 255))
        }
        for kind in ScopeKind.allCases {
            try await report("\(kind)") { _ = try await meter.measure(frame, as: kind) }
            try await report("\(kind), drawn") { _ = try await meter.traces(of: frame, as: kind) }
        }
        try await report("false color") { _ = try await meter.falseColor(frame) }
        try await report("histogram (existing)") { _ = try await RGBHistogram.measure(frame) }
    }

    private func report(_ name: String, _ work: () async throws -> Void) async throws {
        try await work()
        var times: [Duration] = []
        for _ in 0..<40 {
            let start = ContinuousClock.now
            try await work()
            times.append(ContinuousClock.now - start)
        }
        times.sort()
        print("ScopeProbe \(name): median \(times[20]), slowest \(times[39])")
    }
}
