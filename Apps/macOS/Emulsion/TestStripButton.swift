import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI

struct TestStripButton: View {
    let session: EditSession
    @State private var showing = false

    var body: some View {
        Button("Test Strip", systemImage: "film.stack") { showing = true }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .help("Test Strip · Compare five prints (⇧⌘T)")
            .sheet(isPresented: $showing) {
                PrintSheet(session: session)
                    .environment(\.previewScope, nil)
            }
    }
}

private struct PrintSheet: View {
    let session: EditSession
    @Environment(\.dismiss) private var dismiss
    @State private var strip = TestStrip.exposure
    @State private var choice: Int?
    private let amber = Color.printAmber

    var body: some View {
        let prints = strip.prints(of: session.adjustments)
        let selected = choice ?? prints.firstIndex(of: session.adjustments) ?? 2
        VStack(spacing: 16) {
            HStack {
                Label("Test Strip", systemImage: "film.stack").font(.title2.bold())
                Spacer()
                Picker("Vary", selection: $strip) {
                    Text("Exposure").tag(TestStrip.exposure)
                    Text("Warmth").tag(TestStrip.warmth)
                    Text(session.adjustments.process == .film ? "Grain" : "Noise").tag(TestStrip.grain)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    .onChange(of: strip) { choice = nil }
            }
            RenderedPhoto(url: session.url, adjustments: prints[selected])
                .accessibilityLabel("Selected print")
            HStack(spacing: 8) {
                ForEach(prints.indices, id: \.self) { index in
                    let edit = prints[index]
                    Button {
                        choice = index
                    } label: {
                        VStack(spacing: 8) {
                            RenderedPhoto(url: session.url, adjustments: edit, contentMode: .fill)
                                .frame(height: 95).clipShape(.rect(cornerRadius: 4))
                            HStack {
                                Text("0\(index + 1)").foregroundStyle(.secondary)
                                Spacer()
                                if edit == session.adjustments {
                                    Image(systemName: "circle.fill").font(.system(size: 6)).accessibilityLabel("Current")
                                }
                                Text(strip.value(in: edit), format: .number.precision(.fractionLength(2)).sign(strategy: .always()))
                                if strip == .exposure { Text("EV") }
                            }.font(.system(.caption, design: .monospaced, weight: .medium))
                        }
                        .padding(6).background(.white.opacity(0.055), in: .rect(cornerRadius: 8))
                        .overlay { RoundedRectangle(cornerRadius: 8).stroke(selected == index ? amber : .clear, lineWidth: 2) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected == index ? .isSelected : [])
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [])
                }
            }
            HStack {
                Text("Press 1–5 to preview a print").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.borderless).tint(.secondary).padding(
                    .horizontal, 10)
                Button("Apply Print") {
                    session.adjustments = prints[selected]
                    dismiss()
                }.keyboardShortcut(.defaultAction).buttonStyle(.glassProminent).tint(amber).foregroundStyle(.black)
            }
        }
        .padding(22).frame(width: 840, height: 590)
        .background(Color(white: 0.075)).environment(\.colorScheme, .dark)
    }
}
