import EmulsionKit
import EmulsionUI
import SwiftUI
import UIKit

struct PhotoGrid: View {
    @Binding var selection: LibrarySelection
    let transition: Namespace.ID
    /// Shown as a contact sheet, a section for each roll; nil for one grid of the whole library.
    var rolls: [PhotoRoll]? = nil
    var columnCount: Int? = nil
    var previewID: PhotoRecord.ID? = nil
    let edit: (PhotoRecord.ID) -> Void
    let activate: (PhotoRecord.ID) -> Void

    @Environment(PhotoStore.self) private var store
    @Namespace private var gridSpace
    @State private var cellFrames: [PhotoRecord.ID: CGRect] = [:]
    @State private var selectionDrag: SelectionDrag?
    /// Three columns on a 402 pt wide iPhone; more as the canvas widens.
    private static let minimumCellWidth: CGFloat = 110
    private var spacing: CGFloat { rolls == nil ? FilmLabLayout.gridSpacing : FilmLabLayout.compact }
    private var adaptiveColumn: GridItem { GridItem(.adaptive(minimum: Self.minimumCellWidth), spacing: spacing) }
    private var shownPhotos: [PhotoRecord] { rolls?.flatMap { $0.frames.map(\.photo) } ?? store.photos }

    private var columns: [GridItem] {
        guard let columnCount else { return [adaptiveColumn] }
        return Array(repeating: GridItem(.flexible(), spacing: spacing), count: columnCount)
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: spacing) {
                if let rolls {
                    ForEach(rolls) { roll in
                        Section {
                            ForEach(roll.frames) { cell($0.photo, frameNumber: $0.number) }
                        } header: {
                            RollHeader(roll: roll)
                        }
                    }
                } else {
                    ForEach(store.photos) { cell($0) }
                }
            }
            // Without its own identity, the lazy grid keeps the other layout's cells when the contact sheet is switched on.
            .id(rolls == nil)
            .padding(.horizontal, rolls == nil ? 0 : FilmLabLayout.inset)
            .coordinateSpace(name: gridSpace)
            .onPreferenceChange(CellFrames.self) { cellFrames = $0 }
            .gesture(selectionPan)
        }
        .onChange(of: selection.isActive) { _, _ in endSelectionDrag() }
    }

    private func cell(_ photo: PhotoRecord, frameNumber: Int? = nil) -> some View {
        PhotoCell(
            photo: photo, frameNumber: frameNumber, isPreviewed: previewID == photo.id, selection: $selection, edit: edit,
            activate: activate
        )
        .matchedTransitionSource(id: photo.id, in: transition)
        .background {
            if selection.isActive {
                GeometryReader { geometry in
                    Color.clear.preference(key: CellFrames.self, value: [photo.id: geometry.frame(in: .named(gridSpace))])
                }
            }
        }
    }

    private var selectionPan: GridSelectionPan {
        GridSelectionPan(
            isEnabled: selection.isActive,
            canStartAt: { photo(at: $0) != nil },
            onChange: updateSelection,
            onEnd: endSelectionDrag)
    }

    private func photo(at point: CGPoint) -> PhotoRecord.ID? {
        cellFrames.first(where: { $0.value.contains(point) })?.key
    }

    private func updateSelection(from start: CGPoint, to current: CGPoint) {
        if selectionDrag == nil, let first = photo(at: start) {
            selectionDrag = SelectionDrag(first: first, initial: selection.photos, ordered: shownPhotos.map(\.id))
        }
        guard var drag = selectionDrag, let last = photo(at: current), last != drag.last,
            let start = drag.indices[drag.first], let end = drag.indices[last]
        else { return }
        drag.last = last
        selectionDrag = drag
        let range = drag.ordered[min(start, end)...max(start, end)]
        selection.photos = drag.initial.contains(drag.first) ? drag.initial.subtracting(range) : drag.initial.union(range)
    }

    private func endSelectionDrag() {
        selectionDrag = nil
    }

}

private struct SelectionDrag {
    let first: PhotoRecord.ID
    let initial: Set<PhotoRecord.ID>
    let ordered: [PhotoRecord.ID]
    let indices: [PhotoRecord.ID: Int]
    var last: PhotoRecord.ID?

    init(first: PhotoRecord.ID, initial: Set<PhotoRecord.ID>, ordered: [PhotoRecord.ID]) {
        self.first = first
        self.initial = initial
        self.ordered = ordered
        indices = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($0.element, $0.offset) })
    }
}

private enum CellFrames: PreferenceKey {
    static let defaultValue: [PhotoRecord.ID: CGRect] = [:]

    static func reduce(value: inout [PhotoRecord.ID: CGRect], nextValue: () -> [PhotoRecord.ID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, current in current })
    }
}

private struct GridSelectionPan: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let canStartAt: (CGPoint) -> Bool
    let onChange: (CGPoint, CGPoint) -> Void
    let onEnd: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(converter: converter) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        context.coordinator.canStartAt = canStartAt
        context.coordinator.onChange = onChange
        pan.isEnabled = isEnabled
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.canStartAt = canStartAt
        context.coordinator.onChange = onChange
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let coordinator = context.coordinator
        switch recognizer.state {
        case .began, .changed:
            coordinator.update(recognizer)
        case .ended, .failed, .cancelled:
            coordinator.stopScrolling()
            onEnd()
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let converter: CoordinateSpaceConverter
        var canStartAt: ((CGPoint) -> Bool)?
        var onChange: ((CGPoint, CGPoint) -> Void)?
        private var start: CGPoint?
        private var lastLocation: CGPoint?
        private weak var scrollView: UIScrollView?
        private var scrolling: Task<Void, Never>?

        private static let edgeDistance: CGFloat = 60
        private static let scrollStep: CGFloat = 9
        private static let scrollInterval: Duration = .milliseconds(17)

        init(converter: CoordinateSpaceConverter) { self.converter = converter }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            let location = converter.localLocation
            let translation = converter.localTranslation ?? .zero
            let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
            self.start = start
            return canStartAt?(start) == true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard let scrollView = otherGestureRecognizer.view as? UIScrollView,
                otherGestureRecognizer === scrollView.panGestureRecognizer
            else { return false }
            self.scrollView = scrollView
            return true
        }

        func update(_ pan: UIPanGestureRecognizer) {
            guard let start else { return }
            let location = converter.localLocation
            lastLocation = location
            onChange?(start, location)
            if scrolling == nil, let scrollView = scrollView ?? enclosingScrollView(for: pan) {
                self.scrollView = scrollView
                scrolling = Task { [weak self, weak pan] in
                    while !Task.isCancelled, let pan {
                        guard self != nil else { break }
                        self?.advanceScroll(for: pan)
                        try? await Task.sleep(for: Self.scrollInterval)
                    }
                }
            }
        }

        func stopScrolling() {
            scrolling?.cancel()
            scrolling = nil
        }

        private func advanceScroll(for pan: UIPanGestureRecognizer) {
            guard let scrollView, let start, let lastLocation else { return }
            let insets = scrollView.adjustedContentInset
            let minimum = -insets.top
            let maximum = max(minimum, scrollView.contentSize.height - scrollView.bounds.height + insets.bottom)
            let y = pan.location(in: scrollView).y - scrollView.bounds.minY
            let lowerEdge = scrollView.bounds.height - insets.bottom - Self.edgeDistance
            let upperEdge = insets.top + Self.edgeDistance
            let step: CGFloat
            if y >= lowerEdge {
                step = Self.scrollStep
            } else if y <= upperEdge {
                step = -Self.scrollStep
            } else {
                return
            }

            let offset = scrollView.contentOffset
            let nextY = min(max(offset.y + step, minimum), maximum)
            guard nextY != offset.y else { return }
            scrollView.setContentOffset(CGPoint(x: offset.x, y: nextY), animated: false)
            let location = CGPoint(x: lastLocation.x, y: lastLocation.y + nextY - offset.y)
            self.lastLocation = location
            onChange?(start, location)
        }

        private func enclosingScrollView(for pan: UIPanGestureRecognizer) -> UIScrollView? {
            guard let view = pan.view else { return nil }
            var candidate: UIView? = view.hitTest(pan.location(in: view), with: nil) ?? view
            while let current = candidate {
                if let scrollView = current as? UIScrollView { return scrollView }
                candidate = current.superview
            }
            return nil
        }
    }
}

private struct PhotoCell: View {
    let photo: PhotoRecord
    /// On a contact sheet, which also shows the whole frame.
    let frameNumber: Int?
    let isPreviewed: Bool
    @Binding var selection: LibrarySelection
    let edit: (PhotoRecord.ID) -> Void
    let activate: (PhotoRecord.ID) -> Void

    @Environment(PhotoStore.self) private var store
    private static let selectedWash = 0.3

    private var isSelected: Bool { selection.photos.contains(photo.id) }

    var body: some View {
        Button {
            if selection.isActive { selection.toggle(photo.id) } else { activate(photo.id) }
        } label: {
            VStack(spacing: FilmLabLayout.hairline) {
                thumbnail
                if let frameNumber { caption(frameNumber) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Photo from \(photo.created, format: .dateTime.day().month().year().hour().minute())"))
        .accessibilityValue(spokenDetails)
        .accessibilityAddTraits(isSelected || (!selection.isActive && isPreviewed) ? .isSelected : [])
        .contextMenu {
            if !selection.isActive {
                Button("Edit", systemImage: "slider.horizontal.3") { edit(photo.id) }
                Button("Select", systemImage: "checkmark.circle") { selection.begin(with: photo.id) }
                Button("Delete", systemImage: "trash", role: .destructive) { selection.pendingDeletion = [photo.id] }
            }
        }
    }

    private var thumbnail: some View {
        PhotoThumbnail(url: store.url(for: photo), adjustments: photo.adjustments, contentMode: frameNumber == nil ? .fill : .fit)
            .overlay {
                if isPreviewed && !selection.isActive {
                    Rectangle().strokeBorder(Color.primary, lineWidth: FilmLabLayout.hairline)
                }
            }
            .overlay { if isSelected && frameNumber == nil { Color.white.opacity(Self.selectedWash) } }
            .opacity(isSelected && frameNumber != nil ? 1 - Self.selectedWash : 1)
            .overlay(alignment: .bottomTrailing) {
                if selection.isActive && frameNumber == nil { SelectionBadge(isSelected: isSelected) }
            }
            #if LAB
                .labCaptureTag(photo.id)
            #endif
    }

    /// Carries the selection mark: a whole frame leaves blank space in its corner, where `SelectionBadge` can't be seen.
    private func caption(_ frameNumber: Int) -> some View {
        HStack(spacing: FilmLabLayout.hairline) {
            Text(frameNumber, format: .number)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            if selection.isActive {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(.tint)
            }
        }
        .font(.caption)
    }

    private var spokenDetails: Text {
        let details = [
            frameNumber.map { String(localized: "Frame \($0)") },
            photo.isEdited ? String(localized: "Edited") : nil,
        ]
        return Text(details.compactMap(\.self), format: .list(type: .and, width: .narrow))
    }
}
