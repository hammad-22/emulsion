#if DEBUG
    import EmulsionCore
    import EmulsionKit
    import SwiftUI

    public struct ComponentGallery: View {
        @State private var adjustments = Adjustments()
        @State private var isComparing = false
        @State private var group = AdjustmentGroup.light
        @State private var scope = ScopeDisplay.Panel.waveform
        @State private var selection: [AdjustmentGroup: String] = [:]
        @State private var crop = CropDraft(Framing(), photo: CGSize(width: 4, height: 3))
        private let whiteBalanceAsShot = CameraWhiteBalance(temperature: 5200, tint: 8)
        private let inspectorHeight: CGFloat = 480

        public init() {}

        public var body: some View {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: FilmLabLayout.space) {
                        GlassEffectContainer {
                            HStack(spacing: FilmLabLayout.gap) {
                                Toggle("Compare", systemImage: "square.split.2x1", isOn: $isComparing)
                                    .toggleStyle(.button)
                                Button("Reset Edits", systemImage: "arrow.counterclockwise") { adjustments = Adjustments() }
                            }
                            .buttonStyle(.glass)
                        }
                        HStack {
                            SelectionBadge(isSelected: false)
                            SelectionBadge(isSelected: true)
                        }
                        .background(.gray, in: .rect)
                        AdjustmentPanel(
                            adjustments: $adjustments, group: $group, selection: $selection, whiteBalanceAsShot: whiteBalanceAsShot)
                        AdjustmentInspector(
                            adjustments: $adjustments, group: $group, selection: $selection, whiteBalanceAsShot: whiteBalanceAsShot
                        )
                        .frame(height: inspectorHeight)
                        StraightenPanel(draft: $crop)
                        CropShapeMenu(draft: $crop).buttonStyle(.glass)
                        ScopePanel(panel: $scope)
                        FalseColorKey()
                    }
                    .padding(FilmLabLayout.inset)
                }
                .navigationTitle("Components")
            }
        }
    }

    #Preview("Controls") {
        ComponentGallery()
    }
#endif
