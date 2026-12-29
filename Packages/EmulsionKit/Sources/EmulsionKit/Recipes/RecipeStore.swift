import EmulsionCore
import Foundation
import Observation

/// Saved looks. See Packages/EmulsionKit/NOTES.md, "RecipeStore and RecipeTransfer".
@MainActor @Observable
public final class RecipeStore {
    public var recipes: [Recipe] {
        guard !builtIns.isEmpty || !replacedIDs.isEmpty else { return saved }
        return builtIns + saved.filter { !replacedIDs.contains($0.id) }
    }

    public private(set) var loadError: EmulsionError?
    private var saved: [Recipe] = []
    private var loadedIndex = false
    private var builtIns: [Recipe] = []
    private var replacedIDs: Set<UUID> = []
    private let defaults: UserDefaults
    private let folder: URL
    private var indexURL: URL { folder.appending(path: StoredFileName.recipes) }
    private static let maximumRecipes = 256
    private static let maximumIndexSize = 4 * 1024 * 1024

    public convenience init() {
        self.init(folder: StoredFileName.appFolderURL)
    }

    init(folder: URL, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.folder = folder
        do {
            let data = try Self.read(indexURL, limit: Self.maximumIndexSize)
            let loaded = try JSONDecoder().decode([Recipe].self, from: data)
            guard loaded.count <= Self.maximumRecipes, Set(loaded.map(\.id)).count == loaded.count else {
                throw EmulsionError.recipesUnreadable
            }
            saved = loaded
            loadedIndex = true
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
        } catch {
            loadError = .recipesUnreadable
        }
    }

    package func offerBuiltIn(_ look: Recipe, replacing seed: Recipe? = nil) {
        guard loadError == nil, !builtIns.contains(where: { $0.id == look.id }), !saved.contains(where: { $0.id == look.id }) else {
            return
        }
        if let seed { identifySeed(seed) }
        if !defaults.bool(forKey: Key.deleted(look)) { builtIns.append(look) }
    }

    private enum Key {
        static func deleted(_ look: Recipe) -> String { "deletedBuiltIn.\(look.id)" }
        static func source(_ look: Recipe) -> String { "builtInSource.\(look.id)" }
    }

    // MOV-189 saved a random ID. Remember it once, before the user can save an identical copy.
    private func identifySeed(_ seed: Recipe) {
        let key = Key.source(seed)
        if let source = defaults.string(forKey: key) {
            if let id = UUID(uuidString: source), id != seed.id { replacedIDs.insert(id) }
            return
        }
        let original = saved.first { $0.name == seed.name && $0.summary.isEmpty && $0.adjustments == seed.adjustments }
        if let original {
            replacedIDs.insert(original.id)
        } else if loadedIndex {
            // A previous Lab had a recipe index but no seed left. Honor its deletion.
            defaults.set(true, forKey: Key.deleted(seed))
        }
        defaults.set((original?.id ?? seed.id).uuidString, forKey: key)
    }

    @discardableResult
    public func save(name: String, adjustments: Adjustments) throws -> Recipe {
        let recipe = try Recipe(name: name, adjustments: adjustments)
        try commit(saved + [recipe])
        return recipe
    }

    /// A new identity, so it never overwrites a saved or curated look; importing doesn't apply it.
    @discardableResult
    public func importRecipe(_ data: Data) throws -> Recipe {
        let imported = try Recipe.decode(data)
        let recipe = try Recipe(name: imported.name, summary: imported.summary, adjustments: imported.adjustments)
        try commit(saved + [recipe])
        return recipe
    }

    @discardableResult
    public func importRecipe(at url: URL) throws -> Recipe {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        return try importRecipe(Self.read(url, limit: Recipe.maximumFileSize))
    }

    public func delete(_ recipe: Recipe) throws {
        if let index = builtIns.firstIndex(where: { $0.id == recipe.id }) {
            defaults.set(true, forKey: Key.deleted(recipe))
            builtIns.remove(at: index)
            return
        }
        try commit(saved.filter { $0.id != recipe.id })
    }

    private func commit(_ updated: [Recipe]) throws(EmulsionError) {
        guard loadError == nil else { throw .recipesUnreadable }
        guard updated.count <= Self.maximumRecipes else { throw .recipeSaveFailed }
        do {
            let data = try JSONEncoder().encode(updated)
            guard data.count <= Self.maximumIndexSize else { throw EmulsionError.recipeSaveFailed }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: indexURL, options: .atomic)
        } catch { throw .recipeSaveFailed }
        saved = updated
    }

    private static func read(_ url: URL, limit: Int) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw EmulsionError.invalidRecipe }
        return data
    }
}
