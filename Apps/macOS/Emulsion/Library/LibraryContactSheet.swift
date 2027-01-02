import EmulsionKit
import SwiftUI

struct LibraryFrame: Identifiable {
    let photo: PhotoRecord
    let number: Int
    let rating: Int

    var id: UUID { photo.id }
}

struct LibraryContactSheet: View {
    let title: LocalizedStringKey
    let symbol: String
    let frames: [LibraryFrame]
    let selection: LibrarySelection
    @Binding var thumbnailWidth: Double
    @Binding var oldestFirst: Bool
    let open: (UUID) -> Void
    let rate: (Set<UUID>, Int) -> Void
    let delete: (Set<UUID>) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var sheetFocused: Bool

    private enum Layout {
        static let gutter: CGFloat = 30
        static let frameSpacing: CGFloat = 16
        static let thumbnailWidths = 180.0...350.0
    }

    private struct Day: Identifiable {
        let id: Date
        let frames: [LibraryFrame]
    }

    private var days: [Day] {
        let grouped = Dictionary(grouping: frames) { Calendar.current.startOfDay(for: $0.photo.created) }
        return grouped.map { Day(id: $0.key, frames: $0.value) }
            .sorted { oldestFirst ? $0.id < $1.id : $0.id > $1.id }
    }

    var body: some View {
        ScrollViewReader { scroller in
            sheet
                .onAppear {
                    if let photo = selection.photos.anchor { scroller.scrollTo(photo, anchor: .center) }
                }
                .onChange(of: selection.photos.anchor) { _, photo in
                    if let photo { scroller.scrollTo(photo) }
                }
        }
    }

    private var sheet: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                heading
                if frames.isEmpty {
                    ContentUnavailableView(title, systemImage: symbol, description: Text("No matching photos in your library."))
                        .frame(maxWidth: .infinity, minHeight: 240)
                }
                ForEach(days) { day in
                    daySection(day)
                }
            }
            .padding(Layout.gutter)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background {
            LinearGradient(
                colors: [Color(nsColor: .windowBackgroundColor), Color(nsColor: .underPageBackgroundColor)],
                startPoint: .top, endPoint: .bottom
            )
            .overlay(alignment: .topLeading) {
                Rectangle().fill(LibraryPalette.amber.opacity(colorScheme == .dark ? 0.25 : 0.18))
                    .frame(height: 1)
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($sheetFocused)
        .onKeyPress { press in
            guard press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty else { return .ignored }
            switch press.key {
            case .leftArrow: selection.photos.move(by: -1, in: selection.shown)
            case .rightArrow: selection.photos.move(by: 1, in: selection.shown)
            case .return:
                guard let photo = selection.single else { return .ignored }
                open(photo)
            default:
                guard let value = Int(press.characters), PhotoRatings.range.contains(value), !selection.photos.ids.isEmpty else {
                    return .ignored
                }
                rate(selection.photos.ids, value)
            }
            return .handled
        }
        .toolbar {
            ToolbarItem {
                Slider(value: $thumbnailWidth, in: Layout.thumbnailWidths) { Text("Thumbnail size") }
                    .labelsHidden().frame(width: 110)
            }
            ToolbarItem {
                Button("Reverse Sort Order", systemImage: oldestFirst ? "arrow.up" : "arrow.down") { oldestFirst.toggle() }
                    .help(oldestFirst ? "Oldest first" : "Newest first")
            }
        }
    }

    private var heading: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 7) {
                Text(title)
                    .font(.system(size: 40, weight: .semibold, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                Text("^[\(frames.count) photo](inflect: true)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if selection.photos.ids.count > 1 {
                Text("\(selection.photos.ids.count) Selected").foregroundStyle(.secondary)
                Button("Delete", systemImage: "trash", role: .destructive) { delete(selection.photos.ids) }.buttonStyle(.glass)
            }
            if let photo = selection.single {
                Text("0–5 Rate  ·  ↵ Open")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Press zero through five to rate, or Return to open")
                Button("Open Photo", systemImage: "arrow.up.right") { open(photo) }
                    .buttonStyle(.glass)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 6)
    }

    private func daySection(_ day: Day) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text(day.id, format: .dateTime.weekday(.wide).month(.wide).day().year())
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Rectangle().fill(.quaternary).frame(height: 1)
                Text(day.frames.count, format: .number)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("^[\(day.frames.count) photo](inflect: true)")
            }
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: thumbnailWidth), spacing: Layout.frameSpacing)],
                spacing: Layout.frameSpacing
            ) {
                ForEach(day.frames) { frame in
                    LibraryFrameCard(frame: frame, isSelected: selection.photos.ids.contains(frame.id)) {
                        selection.photos.click(frame.id, .init(NSEvent.modifierFlags), in: selection.shown)
                        sheetFocused = true
                    } open: {
                        open(frame.id)
                    } rate: {
                        rate([frame.id], $0)
                    } delete: {
                        delete(selection.photos.ids.contains(frame.id) ? selection.photos.ids : [frame.id])
                    }
                }
            }
        }
    }
}

private struct LibraryFrameCard: View {
    let frame: LibraryFrame
    let isSelected: Bool
    let select: () -> Void
    let open: () -> Void
    let rate: (Int) -> Void
    let delete: () -> Void

    @State private var hovering = false

    private enum Layout {
        static let radius: CGFloat = 10
        static let inset: CGFloat = 7
        static let aspectRatio: CGFloat = 1.5
    }

    var body: some View {
        VStack(spacing: 3) {
            Button(action: select) {
                FrameThumbnail(photo: frame.photo, contentMode: .fit)
                    .aspectRatio(Layout.aspectRatio, contentMode: .fit)
                    .background(.black, in: .rect(cornerRadius: 6))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture(count: 2).onEnded { open() })
            .accessibilityLabel("Frame \(frame.number)")
            .accessibilityValue(frame.photo.isEdited ? Text("Edited") : Text(verbatim: ""))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction(named: Text("Open photo"), open)
            .contextMenu {
                Button("Open Photo", action: open)
                Divider()
                Button("Delete…", role: .destructive, action: delete)
            }

            HStack(spacing: 5) {
                Text(frame.number.formatted(.number.grouping(.never).precision(.integerLength(3...))))
                    .font(.caption.monospaced().weight(.semibold))
                    .tracking(1.4)
                    .foregroundStyle(LibraryPalette.amber)
                    .accessibilityHidden(true)
                if hovering {
                    Text(frame.photo.isRAW ? "RAW" : URL(fileURLWithPath: frame.photo.fileName).pathExtension.uppercased())
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                RatingControl(rating: frame.rating, set: rate)
            }
            .padding(.horizontal, 3)
        }
        .padding(Layout.inset)
        .background(.primary.opacity(isSelected ? 0.08 : 0.035), in: .rect(cornerRadius: Layout.radius))
        .overlay {
            RoundedRectangle(cornerRadius: Layout.radius)
                .strokeBorder(isSelected ? LibraryPalette.amber : .primary.opacity(hovering ? 0.22 : 0.08))
                .allowsHitTesting(false)
        }
        .onHover { hovering = $0 }
    }
}

extension PhotoSelection.Click {
    fileprivate init(_ modifiers: NSEvent.ModifierFlags) {
        self = modifiers.contains(.command) ? .toggle : modifiers.contains(.shift) ? .extend : .only
    }
}
