import SwiftUI

struct EditorAdjustmentAxis<Content: View>: View {
    let hasDivision: Bool
    @ViewBuilder let content: (Bool) -> Content

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        ToolbarEdgeReader { isVertical in
            content((hasDivision || isVertical) && !textSize.isAccessibilitySize)
        }
    }
}
