import Foundation

/// The hardware identifier, such as "iPhone18,2" or "Mac15,6"; the simulated device's in the Simulator.
package enum DeviceModel {
    package static let identifier: String = {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        #if os(macOS)
            return systemValue(named: "hw.model") ?? ""
        #else
            return systemValue(named: "hw.machine") ?? ""
        #endif
    }()

    private static func systemValue(named name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
        return String(decoding: bytes.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}
