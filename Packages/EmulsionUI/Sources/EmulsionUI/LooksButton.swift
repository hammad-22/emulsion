import EmulsionKit
import SwiftUI

/// Opens the Looks sheet. With `isPresented`, the caller presents `looksSheet` itself, above any
/// layout branch that would rebuild this button and close the sheet with it.
public struct LooksButton: View {
    private let session: EditSession
    private let callerPresentation: Binding<Bool>?
    @State private var ownPresentation = false

    public init(session: EditSession, isPresented: Binding<Bool>? = nil) {
        self.session = session
        callerPresentation = isPresented
    }

    public var body: some View {
        if let callerPresentation {
            button(callerPresentation)
        } else {
            button($ownPresentation).looksSheet(isPresented: $ownPresentation, session: session)
        }
    }

    private func button(_ isPresented: Binding<Bool>) -> some View {
        Button("Looks", systemImage: "camera.filters") { isPresented.wrappedValue = true }
    }
}

extension View {
    public func looksSheet(isPresented: Binding<Bool>, session: EditSession) -> some View {
        sheet(isPresented: isPresented) {
            LooksPicker(session: session)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }
}
