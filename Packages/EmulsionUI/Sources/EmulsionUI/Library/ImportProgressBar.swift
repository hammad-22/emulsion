import EmulsionKit
import SwiftUI

extension View {
    /// Shows imports that take a while at the bottom, with a count and Cancel.
    public func importProgress(_ activity: ImportActivity) -> some View {
        safeAreaInset(edge: .bottom) {
            if activity.isSlow {
                ImportProgressBar(activity: activity).transition(.opacity)
            }
        }
        .animation(.default, value: activity.isSlow)
    }

    /// Tells VoiceOver when an import that takes a while starts and ends.
    public func importAnnouncements(_ activity: ImportActivity) -> some View {
        onChange(of: activity.isSlow) { _, isSlow in
            let words = isSlow ? AttributedString(localized: "Importing photos") : importedAnnouncement(count: activity.imported)
            AccessibilityNotification.Announcement(words).post()
        }
    }
}

func importedAnnouncement(count: Int) -> AttributedString {
    AttributedString(localized: "Imported ^[\(count) photo](inflect: true)")
}

private struct ImportProgressBar: View {
    let activity: ImportActivity
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let widestBar: CGFloat = 360

    var body: some View {
        let layout =
            dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: FilmLabLayout.gap))
            : AnyLayout(HStackLayout(spacing: FilmLabLayout.space))
        layout {
            if activity.total > 1 {
                ProgressView(value: Double(activity.finished), total: Double(activity.total)) { title }
            } else {
                ProgressView { title }.progressViewStyle(.linear)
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
