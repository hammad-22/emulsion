import EmulsionKit
import SwiftUI

extension View {
    /// Shows the imports under way at the bottom, with a count and Cancel, once they take a moment.
    public func importProgress(_ activity: ImportActivity) -> some View {
        modifier(ImportProgressBar(activity: activity))
    }
}

private struct ImportProgressBar: ViewModifier {
    let activity: ImportActivity
    @State private var isShown = false
    private static let delay = Duration.seconds(0.5)
    private let widestBar: CGFloat = 360

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom) {
                if isShown, activity.isActive {
                    bar.transition(.opacity)
                }
            }
            .animation(.default, value: isShown && activity.isActive)
            .task(id: activity.isActive) {
                if activity.isActive {
                    do { try await Task.sleep(for: Self.delay) } catch { return }
                    isShown = true
                    AccessibilityNotification.Announcement(String(localized: "Importing photos")).post()
                } else if isShown {
                    isShown = false
                    AccessibilityNotification.Announcement(String(localized: "Imported ^[\(activity.imported) photo](inflect: true)"))
                        .post()
                }
            }
    }

    private var bar: some View {
        HStack(spacing: FilmLabLayout.space) {
            Group {
                if activity.total > 1 {
                    ProgressView(value: Double(activity.finished), total: Double(activity.total)) { title }
                } else {
                    ProgressView { title }.progressViewStyle(.linear)
                }
            }
            Button("Cancel") { activity.cancel() }
                .disabled(activity.isCanceling)
        }
        .padding(.horizontal, FilmLabLayout.space)
        .padding(.vertical, FilmLabLayout.gap)
        .glassEffect(.regular, in: .rect(cornerRadius: FilmLabLayout.space))
        .frame(maxWidth: widestBar)
        .padding(FilmLabLayout.gap)
    }

    private var title: Text {
        if activity.isCanceling { return Text("Canceling…") }
        guard activity.total > 1 else { return Text("Importing Photo") }
        return Text("Importing \(min(activity.finished + 1, activity.total)) of \(activity.total)").monospacedDigit()
    }
}
