import CoreImage
import EmulsionFixtures
import Foundation
import Testing

@testable import EmulsionCore

/// Calibration sweep of the rim against the film targets (opt-in: EMULSION_HALATION_PROBE=1; PROBE_AMOUNTS and
/// PROBE_STOPS are comma-separated halation amounts and lamp energies, PROBE_LOOK=tungsten for Tungsten 800).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EMULSION_HALATION_PROBE"] != nil))
struct HalationRimProbe {
    @Test func sweep() throws {
        let env = ProcessInfo.processInfo.environment
        let amounts = (env["PROBE_AMOUNTS"] ?? "0.3").split(separator: ",").compactMap { Double($0) }
        let stopsList = (env["PROBE_STOPS"] ?? "10").split(separator: ",").compactMap { Double($0) }
        let look = env["PROBE_LOOK"] == "tungsten" ? CuratedLooks.tungsten800 : CuratedLooks.nightGlow
        let scene = HalationRim.scene(HalationRim.standardSources)
        for amount in amounts {
            for stops in stopsList {
                var a = look
                (a.grain, a.halation, a.highlightEnergyStops) = (0, amount, stops)
                let (excess, codes) = try HalationRim.rendered(scene, a)
                print(
                    String(
                        format: "PROBE k %.4f stops %.1f", Halation.layerReturn(amount: amount, backing: a.backing, greenShare: 0).x, stops)
                )
                for source in HalationRim.standardSources {
                    print("PROBE   \(source.shape): \(HalationRim.profile(excess, around: source, codes: codes))")
                }
            }
        }
    }
}
