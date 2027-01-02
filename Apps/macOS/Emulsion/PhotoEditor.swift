import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI

struct PhotoEditor: View {
    let session: EditSession
    let frames: [LibraryFrame]
    @Binding var copied: Recipe?
    @Binding var inspector: Bool
    @Binding var strip: Bool
    @Bindable var scopes: ScopeDisplay
    let open: (PhotoRecord) -> Void
    @Environment(\.scenePhase) private var scenePhase
    let export: (PhotoExport) -> Void
    let saveToPhotos: () -> Void
    let delete: () -> Void
    @State private var comparison = Comparison.edit
    @State private var zoom = 1.0
    let exporting: Bool
    let rate: (UUID, Int) -> Void
    @State private var editScope = PreviewScope()
    @State private var originalScope = PreviewScope()
    @State private var audition: Audition?
    @State private var holdsOriginal = false
    @State private var reset = false
    @FocusState private var viewerFocused: Bool

    private enum Comparison { case edit, original, both }

    private var index: Int { frames.firstIndex { $0.id == session.photo.id } ?? 0 }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                viewerTools.padding(.horizontal, 16).padding(.vertical, 10)
                HStack(spacing: 6) {
                    if comparison != .edit { canvas(original: true) }
                    if comparison != .original { canvas(original: false) }
                }
                .padding(.horizontal, 16).padding(.bottom, 14)
                HStack(spacing: 14) {
                    RatingControl(rating: frames.first { $0.id == session.photo.id }?.rating ?? 0) { rate(session.photo.id, $0) }
                    Spacer()
                    if comparison != .original {
                        Text("Hold for original  ·  ⌥ Drag for exposure").foregroundStyle(.secondary).font(.caption)
                    }
                    TestStripButton(session: session).buttonStyle(.glass).disabled(comparison == .original)
                }.padding(.horizontal, 18).padding(.bottom, 12)
                if strip { filmstrip }
            }
            .frame(minWidth: 410, maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.075))
            .contentShape(.rect)
            .focusable()
            .focusEffectDisabled()
            .focused($viewerFocused)
            .onKeyPress(phases: [.down, .repeat], action: viewerKey)
            .simultaneousGesture(TapGesture().onEnded { viewerFocused = true })
            if inspector {
                GradeInspector(session: session, audition: $audition, scopePanel: $scopes.panel, isEditable: comparison != .original)
                    .environment(\.previewScope, comparison == .original ? originalScope : editScope)
                    .frame(minWidth: 314, idealWidth: 348, maxWidth: 390)
            }
        }
        .environment(\.colorScheme, .dark)
        .background(Color(white: 0.10))
        .tint(Color.printAmber)
        .toolbar {
            ToolbarItemGroup {
                Group {
                    LooksButton(session: session)
                    StampMenu(session: session, copied: $copied)
                }.disabled(comparison == .original)
                Button("Reset Edits", systemImage: "arrow.counterclockwise") { reset = true }.disabled(!session.isEdited)
            }
            ToolbarItemGroup {
                Toggle("Filmstrip", systemImage: "film", isOn: $strip).keyboardShortcut("f", modifiers: [.option, .command])
                Toggle("Inspector", systemImage: "sidebar.right", isOn: $inspector).keyboardShortcut("i", modifiers: [.option, .command])
            }
            ToolbarItem {
                Menu("Export", systemImage: "square.and.arrow.up") {
                    Button("Export JPEG…") { export(.jpeg) }
                    Button("Export HEIC…") { export(.heic) }
                    Section("For Grading") {
                        Button("Export Negative (DPX)…") { export(.negative) }
                        Button("Export Print LUT…") { export(.printLUT) }
                    }.disabled(!session.hasNegative)
                    Divider()
                    Button("Save to Photos", action: saveToPhotos)
                }.disabled(exporting)
            }
            ToolbarItem {
                Button("Delete Photo", systemImage: "trash", action: delete)
            }
        }
        .confirmationDialog("Reset all adjustments?", isPresented: $reset) {
            Button("Reset Edits", role: .destructive) { session.reset() }
        }
        .onSubmit { viewerFocused = true }
        .onAppear { viewerFocused = true }
        .task { await session.editorAppeared() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { session.save() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            session.save()
        }
    }

    private func step(_ offset: Int) {
        guard frames.indices.contains(index + offset) else { return }
        open(frames[index + offset].photo)
    }

    /// Handled by the focused viewer, not as window shortcuts, so typing in a value field keeps its arrow keys and letters.
    private func viewerKey(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty else { return .ignored }
        switch press.key {
        case .leftArrow: step(-1)
        case .rightArrow: step(1)
        case "l": scopes.showsLoupe.toggle()
        case "f": scopes.showsFalseColor.toggle()
        default: return .ignored
        }
        return .handled
    }

    private var viewerTools: some View {
        HStack(spacing: 12) {
            Button("Previous", systemImage: "chevron.left") { step(-1) }
                .disabled(index == 0).help("Previous photo · ←")
            Text("\(index + 1) / \(frames.count)").monospacedDigit().foregroundStyle(.secondary)
            Button("Next", systemImage: "chevron.right") { step(1) }
                .disabled(index + 1 >= frames.count).help("Next photo · →")
            Spacer()
            if exporting { ProgressView().controlSize(.small) }
            Picker("View", selection: $comparison) {
                Text("Edit").tag(Comparison.edit)
                Text("Original").tag(Comparison.original)
                Image(systemName: "rectangle.split.2x1").accessibilityLabel("Side by side").tag(Comparison.both)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer()
            Toggle("False Color", systemImage: "circle.lefthalf.striped.horizontal", isOn: $scopes.showsFalseColor)
                .toggleStyle(.button).help("False color, brightness in stops · F")
            Toggle("Loupe", systemImage: "plus.magnifyingglass", isOn: $scopes.showsLoupe)
                .toggleStyle(.button).help("Loupe · L")
            Picker("Zoom", selection: $zoom) {
                Text("Fit").tag(1.0)
                Text("2×").tag(2.0)
                Text("4×").tag(4.0)
            }.labelsHidden().fixedSize()
        }.labelStyle(.iconOnly).buttonStyle(.borderless).controlSize(.small)
    }

    private func canvas(original: Bool) -> some View {
        GeometryReader { proxy in
            ScrollView([.horizontal, .vertical]) {
                RenderedPhoto(
                    url: session.url, adjustments: audition?.adjustments ?? session.adjustments, showsOriginal: original || holdsOriginal
                )
                .overlay { if scopes.showsFalseColor { FalseColorOverlay() } }
                .modifier(
                    ViewerTools(scope: original ? originalScope : editScope, session: session, original: original, loupe: scopes.showsLoupe)
                )
                .frame(width: proxy.size.width * zoom, height: proxy.size.height * zoom)
                .modifier(HoldForOriginal(isHolding: $holdsOriginal, isEnabled: !original))
                .accessibilityLabel(original || holdsOriginal ? "Original photo" : "Edited photo")
                .accessibilityAddTraits(.isImage)
                .onTapGesture(count: 2) { zoom = zoom == 1 ? 2 : 1 }
            }
            .defaultScrollAnchor(.center)
            .overlay(alignment: .topLeading) {
                if holdsOriginal, !original {
                    Text("Original").padding(8).glassEffect().padding(8).allowsHitTesting(false)
                } else if let audition, !original {
                    Text("Preview · \(audition.name)")
                        .padding(8).glassEffect().padding(8).allowsHitTesting(false)
                } else if comparison == .both {
                    Text(original ? "Original" : "Edit").font(.caption.bold()).padding(6)
                        .background(.black.opacity(0.7), in: .capsule).padding(8)
                }
            }
            .overlay(alignment: .bottom) {
                if scopes.showsFalseColor { FalseColorKey().padding(10).allowsHitTesting(false) }
            }
        }
    }

    private var filmstrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(frames) { frame in
                        let photo = frame.photo
                        let selected = photo.id == session.photo.id
                        Button {
                            open(photo)
                        } label: {
                            FrameThumbnail(photo: photo).frame(width: 102, height: 66)
                                .overlay(alignment: .topLeading) {
                                    Text(frame.number.formatted(.number.grouping(.never).precision(.integerLength(3...)))).font(
                                        .system(.caption2, design: .monospaced, weight: .bold)
                                    )
                                    .foregroundStyle(selected ? Color.printAmber : .white)
                                    .padding(3).background(.black.opacity(0.7), in: .rect(cornerRadius: 4)).padding(4)
                                }
                                .padding(3).overlay {
                                    if selected { RoundedRectangle(cornerRadius: 9).stroke(Color.printAmber, lineWidth: 1.5) }
                                }
                        }
                        .buttonStyle(.plain).id(photo.id)
                        .accessibilityLabel("Frame \(frame.number)")
                        .accessibilityValue(frame.photo.isEdited ? Text("Edited") : Text(verbatim: ""))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.padding(.horizontal, 16)
            }
            .environment(\.previewScope, nil)
            .frame(height: 98).background(.white.opacity(0.035)).overlay(alignment: .top) { Divider() }
            .task { proxy.scrollTo(session.photo.id, anchor: .center) }
        }
    }
}

/// Press and hold the photo to see the original, as on iPhone.
private struct HoldForOriginal: ViewModifier {
    @Binding var isHolding: Bool
    let isEnabled: Bool
    @GestureState private var isPressed = false
    /// Long enough that a double-click or an Option-drag doesn't flash the original.
    private let holdDuration = 0.3

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(hold, isEnabled: isEnabled)
            .onChange(of: isPressed) { _, isPressed in isHolding = isPressed }
    }

    private var hold: some Gesture {
        LongPressGesture(minimumDuration: holdDuration)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .updating($isPressed) { value, isPressed, _ in
                // An Option-drag that starts slowly is changing exposure, not asking for the original.
                if case .second(true, _) = value, !NSEvent.modifierFlags.contains(.option) { isPressed = true }
            }
    }
}
