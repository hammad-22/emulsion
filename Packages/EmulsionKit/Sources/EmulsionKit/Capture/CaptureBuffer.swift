import Foundation

#if os(iOS)
    import os
#endif

/// Room in memory for photos taken but not stored yet, counted in bytes. See Packages/EmulsionKit/NOTES.md, "CaptureBuffer".
struct CaptureBuffer {
    private struct Press {
        var photos: Int
        var bytes: Int
    }

    let capacity: Int
    private var presses: [Int: Press] = [:]

    init(capacity: Int = Self.deviceCapacity()) {
        self.capacity = capacity
    }

    var photoCount: Int { presses.values.reduce(0) { $0 + $1.photos } }
    var usedBytes: Int { presses.values.reduce(0) { $0 + $1.bytes } }

    /// An empty buffer takes any press, so a photo larger than the whole buffer can still be taken.
    func hasRoom(for bytes: Int) -> Bool { presses.isEmpty || usedBytes + bytes <= capacity }

    mutating func reserve(_ bytes: Int, photos: Int, for press: Int) {
        presses[press] = Press(photos: photos, bytes: bytes)
    }

    /// Once the photos of `press` arrived: what they really hold, and only those that came.
    mutating func fill(_ press: Int, with photos: [CapturedPhoto]) {
        presses[press] = photos.isEmpty ? nil : Press(photos: photos.count, bytes: photos.reduce(0) { $0 + $1.byteCount })
    }

    mutating func removePhoto(ofSize bytes: Int, from press: Int) {
        guard var stored = presses[press] else { return }
        stored.photos -= 1
        stored.bytes -= bytes
        presses[press] = stored.photos > 0 ? stored : nil
    }

    /// Apple's figures for ProRAW files, 25 MB at 12 MP and 75 MB at 48 MP (support.apple.com/en-us/119916); Bayer RAW is
    /// assumed to be no larger.
    static func expectedBytes(_ resolution: AppSettings.Resolution, frames: Int) -> Int {
        frames * (resolution == .full ? 75_000_000 : 25_000_000)
    }

    /// Twelve photos at 12 MP or four at 48 MP; a judgment, to be measured on a phone (MOV-245).
    private static let largestCapacity = 300_000_000
    /// The camera, the viewfinder and a full-size export need the rest.
    private static let shareOfAvailableMemory = 4

    private static func deviceCapacity() -> Int {
        #if os(iOS) && !targetEnvironment(simulator)
            min(largestCapacity, os_proc_available_memory() / shareOfAvailableMemory)
        #else
            largestCapacity
        #endif
    }
}

extension CapturedPhoto {
    var byteCount: Int { darkFrames.reduce(data.count) { $0 + $1.data.count } }
}
