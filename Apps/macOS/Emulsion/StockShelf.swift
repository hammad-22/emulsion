import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI

extension Color {
    static let printAmber = Color(red: 1, green: 0.68, blue: 0.29)
}

/// Stock specimens use a fixed base development so slider drags only render the main viewer.
struct StockShelf: View {
    let session: EditSession
    @Binding var audition: Audition?

    var body: some View {
        HStack(spacing: 8) {
            specimen(String(localized: "Daylight"), detail: "Film", stock: .standard)
            specimen(String(localized: "Tungsten"), detail: "Film", stock: .tungsten)
            specimen(String(localized: "Digicam"), detail: "Digital", stock: nil)
        }
        .environment(\.previewScope, nil)
        .onDisappear { audition = nil }
    }

    private func specimen(_ title: String, detail: LocalizedStringKey, stock: FilmStockChoice?) -> some View {
        let current = session.adjustments
        let selected = current.process == .digicam ? stock == nil : stock == current.stock
        var base = Adjustments.defaults(for: stock == nil ? .digicam : .film)
        base.stock = stock ?? .standard
        base.framing = current.framing
        var edit = current.converted(to: stock == nil ? .digicam : .film)
        edit.stock = stock ?? edit.stock
        return Button {
            session.adjustments = edit
            audition = nil
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                RenderedPhoto(url: session.url, adjustments: base, contentMode: .fill)
                    .frame(height: 50).clipShape(.rect(cornerRadius: 5))
                    .overlay(alignment: .topTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                                .foregroundStyle(.black, Color.printAmber).padding(4)
                        }
                    }
                Text(title).font(.caption.bold())
                    .foregroundStyle(selected ? Color.printAmber : Color.primary)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            .padding(5)
            .background(.white.opacity(selected ? 0.085 : 0.035), in: .rect(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Color.printAmber : .clear) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hovering in
            if hovering, !selected {
                audition = Audition(name: title, adjustments: edit)
            } else if audition?.name == title {
                audition = nil
            }
        }
    }
}

/// An edit shown in the viewer while the pointer rests on its swatch; the photo's own edit doesn't change.
struct Audition {
    let name: String
    let adjustments: Adjustments
}
