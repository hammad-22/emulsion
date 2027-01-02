import EmulsionCore
import EmulsionKit
import SwiftUI

/// A photo developed and printed with its adjustments, or the untouched original for
/// before/after, rendered off the main actor at the size it's shown.
/// Until the first render, it shows a cached thumbnail of this exact edit, or for the edited
/// photo the service's latest render of it unless this render failed (so a layout rebuilt by
/// a fold doesn't flash); failing those, a thumbnail or filled frame waits as a quiet placeholder and any other shows progress.
/// Re-renders when the edit or size changes, or when the app comes back after a failed render (`RenderRetry`), keeping
/// the last image so slider drags don't flash and showing each render that finishes during a drag (`RenderOrder`), at
/// the service's priority for its size, and
/// once more when a render was made while the photo's clipped light was being measured (`RenderService.refinableImage`).
/// The lab build (MOV-189) sets `renderVariant` around it to render with its tuning, show one effect alone, or show another
/// edit instead of the original; the main app never sets it.
public struct RenderedPhoto: View {
    private let url: URL
    private let adjustments: Adjustments
    private let contentMode: ContentMode
    private let showsOriginal: Bool
    private let allowsZoom: Bool
    private let isThumbnail: Bool
    private let maxPixels: CGFloat

    @Environment(\.renderService) private var renderService
    @Environment(\.displayScale) private var displayScale
    @Environment(\.renderVariant) private var renderVariant
    @Environment(\.previewScope) private var scope
    @Environment(\.scenePhase) private var scenePhase
    @State private var image: CGImage?
    @State private var failed = false
    @State private var renderScale: CGFloat = 1
    @State private var order = RenderOrder()
    @State private var retry = RenderRetry()

    /// `maxPixels` caps the longest side rendered: `RenderService.thumbnailMaxDimension` keeps a large grid cell's render
    /// in the thumbnail cache.
    public init(
        url: URL, adjustments: Adjustments, contentMode: ContentMode = .fit, showsOriginal: Bool = false, allowsZoom: Bool = false,
        isThumbnail: Bool = false, maxPixels: CGFloat = .infinity
    ) {
        self.maxPixels = maxPixels
        self.url = url
        self.adjustments = adjustments
        self.contentMode = contentMode
        self.showsOriginal = showsOriginal
        self.allowsZoom = allowsZoom
        self.isThumbnail = isThumbnail
    }

    public var body: some View {
        GeometryReader { proxy in
            let request = Request(
                url: url, adjustments: adjustments, showsOriginal: showsOriginal, pixels: pixels(for: proxy.size),
                variant: showsOriginal ? renderVariant : renderVariant.withoutComparison)
            content(request)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .task(
                    id: Attempt(request: request, number: retry.attempt), priority: RenderService.priority(forMaxDimension: request.pixels)
                ) { await render(request) }
        }
        .clipped()
        .onChange(of: scenePhase) { if scenePhase == .active { retry.appBecameActive() } }
    }

    /// The last render, or until there is one, the cached thumbnail for this exact request (a
    /// photo scrolled back into the library grid appears without a placeholder frame), or the
    /// latest render of the edit. An original never borrows an edited frame.
    @ViewBuilder private func content(_ request: Request) -> some View {
        if let image = Self.shownImage(
            rendered: scope?.image ?? image, thumbnail: cachedThumbnail(request), latestEdit: latestEdit(request), failed: failed)
        {
            photo(image)
        } else if failed {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
                .accessibilityLabel("This photo couldn't be rendered")
        } else if isThumbnail || contentMode == .fill {
            Rectangle().fill(.quaternary)
        } else {
            ProgressView()
        }
    }

    @ViewBuilder private func photo(_ image: CGImage) -> some View {
        #if os(iOS)
            if allowsZoom, contentMode == .fit {
                ZoomablePhoto(image: image) { scale in
                    if scale > 1, renderScale == 1 { renderScale = PhotoScrollView.detailScale }
                }
            } else {
                fittedImage(image)
            }
        #else
            fittedImage(image)
        #endif
    }

    private func fittedImage(_ image: CGImage) -> some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .aspectRatio(contentMode: contentMode)
    }

    /// What to show before falling back to a placeholder: a failed render shows its failure
    /// rather than an older stand-in that would pass for the current edit.
    static func shownImage(
        rendered: CGImage?, thumbnail: @autoclosure () -> CGImage?, latestEdit: @autoclosure () -> CGImage?, failed: Bool
    ) -> CGImage? {
        rendered ?? thumbnail() ?? (failed ? nil : latestEdit())
    }

    private func cachedThumbnail(_ request: Request) -> CGImage? {
        guard request.isWholeEdit else { return nil }
        return renderService.cachedThumbnail(request.url, request.adjustments, maxDimension: request.pixels, tuning: request.variant.tuning)
    }

    private func latestEdit(_ request: Request) -> CGImage? {
        guard request.isWholeEdit else { return nil }
        return renderService.latestRender(request.url, request.adjustments, tuning: request.variant.tuning)
    }

    /// Longest side of the frame in pixels, so the preview is sharp but no larger than shown.
    private func pixels(for size: CGSize) -> CGFloat {
        min(maxPixels, max(size.width, size.height) * displayScale * renderScale)
    }

    private func render(_ request: Request) async {
        guard request.pixels > 0 else { return }
        let ticket = scope?.begin() ?? order.begin()
        let activation = retry.activations
        do {
            guard let (adjustments, variant) = Self.shownEdit(request) else {
                let original = try await renderService.original(
                    request.url, framing: request.adjustments.framing, maxDimension: request.pixels)
                await present(original, ticket: ticket)
                return
            }
            let (rendered, refinement) = try await renderService.refinableImage(
                request.url, adjustments, maxDimension: request.pixels, variant: variant)
            guard await present(rendered, ticket: ticket) else { return }
            // Made without the photo's measured clipped light (MOV-148) or its map being measured (MOV-158): once it lands,
            // render the edit again.
            guard let refinement else { return }
            await refinement.value
            try Task.checkCancellation()
            let refined = try await renderService.image(request.url, adjustments, maxDimension: request.pixels, variant: variant)
            await present(refined, ticket: ticket)
        } catch is CancellationError {
        } catch {
            failed = image == nil
            retry.renderFailed(ticket, startedAt: activation)
        }
    }

    /// False when a newer frame is already shown.
    @discardableResult private func present(_ frame: CGImage, ticket: Int) async -> Bool {
        let isShown = if let scope { await scope.present(frame, ticket: ticket) } else { order.shouldShow(ticket) }
        guard isShown else { return false }
        image = frame
        failed = false
        retry.renderShown(ticket)
        return true
    }

    /// The edit to render and how: the request's own, or while showing the original, the lab's comparison edit in
    /// its place; nil for the original itself.
    private static func shownEdit(_ request: Request) -> (Adjustments, RenderVariant)? {
        guard request.showsOriginal else { return (request.adjustments, request.variant) }
        return request.variant.comparison.map { ($0.adjustments, RenderVariant(tuning: $0.tuning)) }
    }

    private struct Attempt: Equatable {
        let request: Request
        let number: Int
    }

    private struct Request: Equatable {
        let url: URL
        let adjustments: Adjustments
        let showsOriginal: Bool
        let pixels: CGFloat
        /// Only while showing the original does the lab's comparison matter, so changing it doesn't restart the edit's
        /// render.
        let variant: RenderVariant

        /// The edit as a whole photo: not the original, not one effect alone.
        var isWholeEdit: Bool { !showsOriginal && variant.rendersWholeEdit(of: adjustments) }
    }
}

extension RenderVariant {
    fileprivate var withoutComparison: RenderVariant {
        var render = self
        render.comparison = nil
        return render
    }
}

extension EnvironmentValues {
    /// How `RenderedPhoto` renders in the lab build (MOV-189); `RenderVariant.standard`, the main app's render, elsewhere.
    @Entry public var renderVariant = RenderVariant.standard
}
