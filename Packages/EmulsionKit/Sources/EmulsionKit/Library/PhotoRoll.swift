import EmulsionCore
import Foundation

/// Photos from one shoot on one film, in the order they joined the library. Derived from the library, never stored.
public struct PhotoRoll: Identifiable, Equatable, Sendable {
    public struct Frame: Identifiable, Equatable, Sendable {
        /// Counted from 1.
        public let number: Int
        public let photo: PhotoRecord
        public var id: PhotoRecord.ID { photo.id }
    }

    /// Never empty.
    public let frames: [Frame]
    public let started: Date
    public let id: PhotoRecord.ID

    /// A longer pause between photos starts a new shoot; artistic.
    static let longestPause: TimeInterval = 3 * 60 * 60

    private init(first: PhotoRecord, rest: [PhotoRecord]) {
        frames = ([first] + rest).enumerated().map { Frame(number: $0.offset + 1, photo: $0.element) }
        started = first.created
        id = first.id
    }

    /// The looks its frames wear, in frame order. A frame that matches none exactly
    /// is matched without its exposure, which is set frame by frame when printing a roll.
    public func looks(among recipes: [Recipe]) -> [Recipe] {
        var worn: [Recipe] = []
        for frame in frames {
            let edit = frame.photo.adjustments
            guard let look = recipes.first(where: { $0.matches(edit) }) ?? recipes.first(where: { $0.matchesIgnoringExposure(edit) }),
                !worn.contains(where: { $0.id == look.id })
            else { continue }
            worn.append(look)
        }
        return worn
    }
}

extension PhotoRoll {
    /// Newest roll first. Grouped by film rather than by the whole look, so tuning a frame never moves it to another roll.
    public static func rolls(of photos: [PhotoRecord]) -> [PhotoRoll] {
        let inOrder = photos.sorted { $0.created < $1.created }
        return shoots(inOrder).flatMap(splitByFilm).reversed()
    }

    private static func shoots(_ photos: [PhotoRecord]) -> [[PhotoRecord]] {
        var shoots: [[PhotoRecord]] = []
        var previous: Date?
        for photo in photos {
            if let previous, photo.created.timeIntervalSince(previous) <= longestPause {
                shoots[shoots.count - 1].append(photo)
            } else {
                shoots.append([photo])
            }
            previous = photo.created
        }
        return shoots
    }

    private static func splitByFilm(_ shoot: [PhotoRecord]) -> [PhotoRoll] {
        Dictionary(grouping: shoot) { Film($0.adjustments) }.values
            .compactMap { photos in photos.first.map { PhotoRoll(first: $0, rest: Array(photos.dropFirst())) } }
            .sorted { ($0.started, $0.id.uuidString) < ($1.started, $1.id.uuidString) }
    }

    private struct Film: Hashable {
        let process: RenderProcess
        /// Nil for the digicam process, which has no film.
        let stock: FilmStockChoice?

        init(_ adjustments: Adjustments) {
            process = adjustments.process
            stock = process == .film ? adjustments.stock : nil
        }
    }
}

extension Recipe {
    fileprivate func matchesIgnoringExposure(_ edit: Adjustments) -> Bool {
        var edit = edit
        edit.exposure = adjustments.exposure
        return matches(edit)
    }
}
