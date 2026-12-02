#if LAB
    import EmulsionKit
    import EmulsionLab
    import EmulsionUI
    import ImageIO
    import SwiftUI

    extension View {
        /// The lab's editor additions (MOV-189), attached from outside the editor so `EditorContent` stays the main
        /// app's: renders the photo with the lab's tuning and hold mode (through `renderVariant`, which `RenderedPhoto`
        /// reads), adds a Lab button to the toolbar that shows `LabPanel`, and draws the numbers overlay. The editor's
        /// single `#if LAB` line, in `EditorScreen`.
        func labEditor(session: EditSession) -> some View {
            modifier(LabEditor(editor: session))
        }
    }

    /// The panel is a sheet with detents on every screen, Duo unfolded included: an `.inspector` here stops the
    /// library from opening the editor (MOV-185 comment, 27 Nov 2026).
    private struct LabEditor: ViewModifier {
        let editor: EditSession

        @Environment(PhotoStore.self) private var store
        @Environment(LabSidecarStore.self) private var sidecar
        @Environment(LabMeasurements.self) private var measurements
        @State private var lab: LabSession?
        @State private var isShowingPanel = false
        @State private var showsNumbers = false

        /// The photo's short side over its long side, from its file header without decoding it.
        @concurrent private static func aspect(of url: URL) async -> Double? {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = properties[kCGImagePropertyPixelWidth] as? Double,
                let height = properties[kCGImagePropertyPixelHeight] as? Double, width > 0, height > 0
            else { return nil }
            return min(width, height) / max(width, height)
        }

        /// Shows the panel's tabs and first rulers while most of the photo stays visible.
        private static let peekHeight: CGFloat = 300

        func body(content: Content) -> some View {
            content
                .environment(\.renderVariant, lab?.render.variant ?? .standard)
                .overlay(alignment: .topLeading) {
                    if showsNumbers, let lab { LabNumbersOverlay(measurements: lab.measurements) }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Lab", systemImage: "flask") { isShowingPanel.toggle() }
                            .disabled(lab == nil)
                            .accessibilityIdentifier(AccessibilityID.labPanelButton)
                    }
                }
                .sheet(isPresented: $isShowingPanel) {
                    if let lab {
                        LabPanel(session: lab, showsNumbers: $showsNumbers)
                            .presentationDetents([.height(Self.peekHeight), .medium, .large])
                            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    }
                }
                .task(id: editor.photo.id) {
                    let session = LabSession(editor: editor, store: store, sidecar: sidecar, measurements: measurements)
                    lab = session
                    // Photos the lab camera didn't take (imports, samples) have no capture size to name leak causes by.
                    if session.photoAspect == nil { session.photoAspect = await Self.aspect(of: editor.url) }
                }
                .onDisappear { lab?.close() }
        }
    }
#endif
