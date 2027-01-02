import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI

/// Crop, straighten, rotate and flip one photo (MOV-236). Works on a draft: Done makes one edit, Cancel none.
struct CropScreen: View {
    let session: EditSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.renderService) private var renderService
    @State private var draft: CropDraft?
    @State private var isUnreadable = false

    var body: some View {
        NavigationStack {
            Group {
                if let draft = Binding($draft) {
                    CropContent(session: session, draft: draft)
                } else if isUnreadable {
                    ContentUnavailableView("This photo can't be cropped", systemImage: "crop")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
            .navigationTitle("Crop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Reset Crop", systemImage: "arrow.counterclockwise") { draft?.reset() }
                        .disabled(draft?.canReset != true)
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", action: finish)
                        .buttonStyle(.glassProminent)
                        .tint(.white)
                        .foregroundStyle(.black)
                        .disabled(draft == nil)
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(.white)
        .task {
            guard draft == nil else { return }
            guard let size = await renderService.uprightSize(of: session.url) else {
                isUnreadable = true
                return
            }
            draft = CropDraft(session.adjustments.framing, photo: size, process: session.adjustments.process)
        }
    }

    private func finish() {
        if let draft { session.adjustments.framing = draft.result }
        dismiss()
    }
}

private struct CropContent: View {
    let session: EditSession
    @Binding var draft: CropDraft

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var textSize

    private let sidePanelWidth: CGFloat = 128
    private let narrowSidePanelWidth: CGFloat = 96
    private let largestPanelFraction: CGFloat = 0.55

    var body: some View {
        GeometryReader { geometry in
            layout(geometry)
                .toolbar {
                    // The largest text gets these as labelled buttons under the ruler; a bar's stay small.
                    if !textSize.isAccessibilitySize { bottomBar }
                }
        }
    }

    @ToolbarContentBuilder private var bottomBar: some ToolbarContent {
        ToolbarItemGroup(placement: .bottomBar) {
            rotateButton
            flipButton
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            if #available(iOS 27.1, *) {
                EditorAdjustmentAxis(hasDivision: false) { isVertical in CropShapeMenu(draft: $draft, showsTitle: !isVertical) }
            } else {
                CropShapeMenu(draft: $draft)
            }
        }
    }

    @ViewBuilder private func layout(_ geometry: GeometryProxy) -> some View {
        if #available(iOS 27.1, *) {
            let isExpanded = geometry.isExpandedCanvas(horizontalSizeClass: horizontalSizeClass, verticalSizeClass: verticalSizeClass)
            if isExpanded {
                let axis: Axis = textSize.isAccessibilitySize ? .horizontal : .vertical
                ArrangementWorkspace(showsInspector: true, narrowInspectorWidth: axis == .vertical ? sidePanelWidth : nil) {
                    stage
                } inspector: {
                    controls(axis)
                }
            } else {
                UnobscuredContent {
                    GeometryReader { compactLayout($0.size) }
                }
            }
        } else {
            compactLayout(geometry.size)
        }
    }

    /// The ruler beside the photo on a short canvas, under it elsewhere. A folded Duo has its bars at the side already, and
    /// a ruler there too would leave the photo a third of the width.
    @ViewBuilder private func compactLayout(_ size: CGSize) -> some View {
        if size.width > size.height && !textSize.isAccessibilitySize {
            HStack(spacing: FilmLabLayout.compact) {
                stage
                controls(.vertical).frame(width: narrowSidePanelWidth)
            }
            .padding(.horizontal, FilmLabLayout.compact)
        } else if size.width > size.height {
            HStack(spacing: FilmLabLayout.compact) {
                stage
                controls(.horizontal).frame(width: size.width * largestPanelFraction)
            }
        } else {
            VStack(spacing: FilmLabLayout.compact) {
                stage
                controls(.horizontal)
                    .padding(.horizontal, FilmLabLayout.inset)
                    .frame(maxHeight: textSize.isAccessibilitySize ? size.height * largestPanelFraction : nil)
                    .fixedSize(horizontal: false, vertical: !textSize.isAccessibilitySize)
            }
        }
    }

    private var stage: some View {
        CropStage(url: session.url, adjustments: session.adjustments, draft: $draft)
    }

    @ViewBuilder private func controls(_ axis: Axis) -> some View {
        if textSize.isAccessibilitySize {
            ScrollView {
                VStack(spacing: FilmLabLayout.gap) {
                    StraightenPanel(draft: $draft)
                    Group {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: FilmLabLayout.gap) { turnButtons }
                            VStack(spacing: FilmLabLayout.gap) { turnButtons }
                        }
                        CropShapeMenu(draft: $draft)
                    }
                    .labelStyle(.titleOnly)
                    .buttonStyle(.glass)
                    .controlSize(.large)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        } else {
            StraightenPanel(draft: $draft, axis: axis)
                .frame(maxWidth: axis == .vertical ? sidePanelWidth : .infinity)
        }
    }

    @ViewBuilder private var turnButtons: some View {
        rotateButton
        flipButton
    }

    private var rotateButton: some View {
        Button("Rotate", systemImage: "rotate.right") { draft.turnClockwise() }
    }

    private var flipButton: some View {
        Button("Flip", systemImage: "arrow.trianglehead.left.and.right.righttriangle.left.righttriangle.right") { draft.flip() }
    }
}

extension View {
    /// Presents the crop screen over the editor.
    func cropScreen(isPresented: Binding<Bool>, session: EditSession) -> some View {
        fullScreenCover(isPresented: isPresented) { CropScreen(session: session) }
    }
}
