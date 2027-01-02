import SwiftUI

/// Credits and license texts for the outside work in the apps. Everything but the source links works offline.
public struct AcknowledgmentsView: View {
    public init() {}

    public var body: some View {
        Form {
            ForEach(Acknowledgment.all) { item in
                Section {
                    VStack(alignment: .leading) {
                        Text(verbatim: item.title).font(.headline)
                        Text(verbatim: item.credit)
                        if item.isChanged { Text("Changed for Emulsion.") }
                        Text(item.terms).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    if let source = item.source { Link("Source", destination: source).accessibilityLabel(Text("Source for \(item.title)")) }
                    if let license = item.licenseText {
                        VStack(alignment: .leading, spacing: FilmLabLayout.gap) {
                            ForEach(license.components(separatedBy: "\n\n"), id: \.self) { Text(verbatim: $0) }
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Acknowledgments")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

#Preview {
    NavigationStack { AcknowledgmentsView() }
}
