import EmulsionKit
import SwiftUI

extension View {
    /// Shows imports that take a while at the bottom, with a count and Cancel.
    public func importProgress(_ activity: ImportActivity) -> some View {
        let title =
            activity.total > 1
            ? Text("Importing \(min(activity.finished + 1, activity.total)) of \(activity.total)")
            : Text("Importing Photo")
        return photoProgress(
            title, finished: activity.finished, total: activity.isSlow ? activity.total : 0,
            isCanceling: activity.isCanceling, cancel: activity.cancel)
    }

    /// Pass zero for total when the progress bar should be hidden.
    public func photoProgress(
        _ title: Text, finished: Int, total: Int, isCanceling: Bool, cancel: @escaping () -> Void
    ) -> some View {
        safeAreaInset(edge: .bottom) {
            if total > 0 {
                PhotoProgressBar(
                    title: isCanceling ? Text("Canceling…") : title.monospacedDigit(),
                    finished: finished, total: total, isCanceling: isCanceling, cancel: cancel
                ).transition(.opacity)
            }
        }
        .animation(.default, value: total > 0)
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

private struct PhotoProgressBar: View {
    let title: Text
    let finished: Int
    let total: Int
    let isCanceling: Bool
    let cancel: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let widestBar: CGFloat = 360

    var body: some View {
        let layout =
            dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: FilmLabLayout.gap))
            : AnyLayout(HStackLayout(spacing: FilmLabLayout.space))
        layout {
            if total > 1 {
                ProgressView(value: Double(finished), total: Double(total)) { title }
            } else {
                ProgressView { title }.progressViewStyle(.linear)
            }
            Button("Cancel") { cancel() }
                .disabled(isCanceling)
        }
        .padding(.horizontal, FilmLabLayout.space)
        .padding(.vertical, FilmLabLayout.gap)
        .glassEffect(.regular, in: .rect(cornerRadius: FilmLabLayout.space))
        .frame(maxWidth: widestBar)
        .padding(FilmLabLayout.gap)
    }
}
