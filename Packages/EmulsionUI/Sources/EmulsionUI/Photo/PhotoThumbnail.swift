import EmulsionCore
import SwiftUI

public struct PhotoThumbnail: View {
    private let url: URL
    private let adjustments: Adjustments
    private let contentMode: ContentMode

    /// `.fill` crops to the square; `.fit` shows the whole frame inside it.
    public init(url: URL, adjustments: Adjustments, contentMode: ContentMode = .fill) {
        self.url = url
        self.adjustments = adjustments
        self.contentMode = contentMode
    }

    public var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { RenderedPhoto(url: url, adjustments: adjustments, contentMode: contentMode, isThumbnail: true) }
            .clipped()
            .contentShape(.rect)
    }
}
