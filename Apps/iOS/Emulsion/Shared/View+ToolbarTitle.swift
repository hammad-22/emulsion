import SwiftUI

extension View {
    /// Shows a label's title in a horizontal toolbar; a vertical one keeps the icon-only default.
    func titleInHorizontalToolbar() -> some View {
        ToolbarEdgeReader { isVertical in
            if isVertical {
                self
            } else {
                labelStyle(.titleAndIcon)
            }
        }
    }
}
