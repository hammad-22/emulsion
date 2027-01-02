import SwiftUI

/// Tells its content whether the system put the toolbar at the side of the screen, as on iPhone Duo.
struct ToolbarEdgeReader<Content: View>: View {
    @ViewBuilder let content: (_ isVertical: Bool) -> Content

    var body: some View {
        if #available(iOS 27.1, *) {
            Reader(content: content)
        } else {
            content(false)
        }
    }

    @available(iOS 27.1, *)
    private struct Reader: View {
        let content: (Bool) -> Content
        @Environment(\.toolbarVerticalEdge) private var verticalEdge

        var body: some View { content(verticalEdge != nil) }
    }
}
