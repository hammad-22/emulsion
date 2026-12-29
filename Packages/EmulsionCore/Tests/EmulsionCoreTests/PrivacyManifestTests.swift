import Foundation
import Testing

/// Apple rejects an app that uses a "required reason" API its privacy manifest doesn't declare (MOV-90). The packages
/// are linked into the apps' own executables, so each app's manifest covers its sources and theirs. Names and reason
/// codes: developer.apple.com, "NSPrivacyAccessedAPIType" and "NSPrivacyAccessedAPITypeReasons" (read 29 Dec 2026).
struct PrivacyManifestTests {
    static let manifests = ["iOS", "macOS"].map { "Apps/\($0)/Emulsion/PrivacyInfo.xcprivacy" }
    static let linkedSources = [
        "Packages/EmulsionCore/Sources/EmulsionCore", "Packages/EmulsionKit/Sources", "Packages/EmulsionUI/Sources",
    ]

    /// The names in Swift source that use each category. `@AppStorage` and `@SceneStorage` are SwiftUI's way to user defaults.
    static let names: [String: [String]] = [
        "NSPrivacyAccessedAPICategoryUserDefaults": ["UserDefaults", "AppStorage", "SceneStorage"],
        "NSPrivacyAccessedAPICategoryFileTimestamp": [
            "creationDate", "modificationDate", "fileModificationDate", "contentModificationDateKey", "creationDateKey",
            "getattrlist", "getattrlistbulk", "fgetattrlist", "getattrlistat", "stat", "fstat", "fstatat", "lstat",
        ],
        "NSPrivacyAccessedAPICategorySystemBootTime": ["systemUptime", "mach_absolute_time"],
        "NSPrivacyAccessedAPICategoryDiskSpace": [
            "volumeAvailableCapacityKey", "volumeAvailableCapacityForImportantUsageKey",
            "volumeAvailableCapacityForOpportunisticUsageKey", "volumeTotalCapacityKey", "systemFreeSize", "systemSize",
            "statfs", "statvfs", "fstatfs", "fstatvfs",
        ],
        "NSPrivacyAccessedAPICategoryActiveKeyboards": ["activeInputModes"],
    ]

    /// The reasons that are true of this app: its own settings, and files in its own container. A new one needs the
    /// use checked against Apple's wording first.
    static let reasons: [String: [String]] = [
        "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
        "NSPrivacyAccessedAPICategoryFileTimestamp": ["C617.1"],
    ]

    struct Manifest: Decodable {
        struct AccessedAPI: Decodable {
            let type: String
            let reasons: [String]

            private enum CodingKeys: String, CodingKey {
                case type = "NSPrivacyAccessedAPIType"
                case reasons = "NSPrivacyAccessedAPITypeReasons"
            }
        }

        let isTracking: Bool
        let accessedAPIs: [AccessedAPI]

        private enum CodingKeys: String, CodingKey {
            case isTracking = "NSPrivacyTracking"
            case accessedAPIs = "NSPrivacyAccessedAPITypes"
        }
    }

    static func categories(in source: String) -> Set<String> {
        let words = Set(source.split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init))
        return Set(names.filter { !words.isDisjoint(with: $0.value) }.keys)
    }

    @Test(arguments: manifests)
    func manifestDeclaresWhatTheAppUses(path: String) throws {
        var root = URL(filePath: #filePath)
        while !FileManager.default.fileExists(atPath: root.appending(path: "LICENSE").path), root.path != "/" {
            root.deleteLastPathComponent()
        }
        let file = root.appending(path: path)
        let manifest = try PropertyListDecoder().decode(Manifest.self, from: Data(contentsOf: file))
        #expect(!manifest.isTracking)

        var used: Set<String> = []
        for folder in [file.deletingLastPathComponent()] + Self.linkedSources.map({ root.appending(path: $0) }) {
            var scanned = 0
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
            while let source = files?.nextObject() as? URL {
                guard source.pathExtension == "swift" else { continue }
                let text = try String(contentsOf: source, encoding: .utf8)
                used.formUnion(Self.categories(in: text))
                scanned += 1
            }
            #expect(scanned > 0, "no Swift sources in \(folder.lastPathComponent)")
        }

        #expect(Set(manifest.accessedAPIs.map(\.type)) == used, "\(path) must declare exactly the categories the sources use")
        for api in manifest.accessedAPIs {
            #expect(api.reasons == Self.reasons[api.type], "check the use against Apple's wording for \(api.type)")
        }
    }

    @Test func findsWholeNamesOnly() {
        #expect(Self.categories(in: "info.systemUptime") == ["NSPrivacyAccessedAPICategorySystemBootTime"])
        #expect(Self.categories(in: "@AppStorage(key) var x") == ["NSPrivacyAccessedAPICategoryUserDefaults"])
        #expect(Self.categories(in: "let state = static_stat").isEmpty)
    }
}
