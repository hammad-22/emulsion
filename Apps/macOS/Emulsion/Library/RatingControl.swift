import EmulsionKit
import SwiftUI

struct RatingControl: View {
    let rating: Int
    let set: (Int) -> Void

    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...PhotoRatings.range.upperBound, id: \.self) { value in
                Button {
                    set(value == rating ? 0 : value)
                } label: {
                    Image(systemName: value <= rating ? "star.fill" : "star")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(value <= rating ? LibraryPalette.amber : .secondary)
                        .frame(width: 16, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(value == rating ? "Clear rating" : "Rate \(value) of 5")
                .accessibilityLabel(value == rating ? "Clear rating" : "Rate \(value) of 5")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Photo rating")
        .accessibilityValue("\(rating) of 5 stars")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(min(rating + 1, PhotoRatings.range.upperBound))
            case .decrement: set(max(rating - 1, PhotoRatings.range.lowerBound))
            @unknown default: break
            }
        }
    }
}

enum LibraryPalette {
    static let amber = Color(
        light: NSColor(srgbRed: 0.53, green: 0.30, blue: 0.07, alpha: 1),
        dark: NSColor(srgbRed: 1, green: 0.73, blue: 0.37, alpha: 1))
}

extension Color {
    fileprivate init(light: NSColor, dark: NSColor) {
        self.init(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            })
    }
}
