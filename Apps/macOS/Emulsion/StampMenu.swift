import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI

struct StampMenu: View {
    let session: EditSession
    @Binding var copied: Recipe?
    @State private var choosing = false
    @State private var groups = Set(StampGroup.allCases)
    @State private var failure: String?

    var body: some View {
        Button("Lift Adjustments", systemImage: "eyedropper") {
            do { copied = try Recipe(name: String(localized: "Lifted Adjustments"), adjustments: session.adjustments) } catch {
                failure = error.localizedDescription
            }
        }
        .keyboardShortcut("c", modifiers: [.shift, .command])
        .help("Lift adjustments from this photo (⇧⌘C)")
        .alert("Couldn’t lift adjustments", isPresented: Binding(isPresenting: $failure), presenting: failure) { _ in
        } message: {
            Text($0)
        }

        Button("Stamp Adjustments", systemImage: "paintbrush") { choosing = true }
            .keyboardShortcut("v", modifiers: [.shift, .command])
            .disabled(copied == nil)
            .help(copied == nil ? "Lift adjustments first" : "Choose adjustments to stamp")
            .popover(isPresented: $choosing) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Stamp Adjustments").font(.headline)
                    choice(.light, "Light")
                    choice(.color, "Color")
                    choice(.texture, "Texture")
                    choice(.film, "Process & Film Lab")
                    Divider()
                    Button("Stamp Selected") {
                        if let copied { session.stamp(copied, groups: groups) }
                        choosing = false
                    }.disabled(groups.isEmpty).keyboardShortcut(.defaultAction)
                }.padding().frame(width: 220)
            }
    }

    private func choice(_ group: StampGroup, _ title: LocalizedStringKey) -> some View {
        Toggle(
            title,
            isOn: Binding(
                get: { groups.contains(group) },
                set: { included in
                    if included { groups.insert(group) } else { groups.remove(group) }
                }))
    }

}
