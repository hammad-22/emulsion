import Foundation

/// Local star ratings keyed by stable photo identity, independent of the library index.
public enum PhotoRatings {
    public static let key = "library.photoRatings"
    public static let range = 0...5

    public static func decode(_ data: Data) -> [UUID: Int] {
        (try? JSONDecoder().decode([UUID: Int].self, from: data)) ?? [:]
    }

    public static func setting(_ rating: Int, for ids: some Sequence<UUID>, in data: Data) -> Data {
        guard range.contains(rating) else { return data }
        guard var ratings = data.isEmpty ? [:] : try? JSONDecoder().decode([UUID: Int].self, from: data) else { return data }
        for id in ids { ratings[id] = rating == 0 ? nil : rating }
        return (try? JSONEncoder().encode(ratings)) ?? data
    }
}
