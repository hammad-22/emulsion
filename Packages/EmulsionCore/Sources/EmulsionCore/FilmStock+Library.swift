import Foundation

extension FilmStock {
    /// Every stock file the engine ships, by name, sorted. The fit tool's library gate checks each one, so every JSON file in
    /// the bundle counts as a stock.
    package static var bundledNames: [String] {
        (Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? [])
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
    }
}
