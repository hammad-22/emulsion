import EmulsionKit
import SwiftUI

struct CameraISOMeter: ViewModifier {
    let model: CameraModel
    let isVisible: Bool
    @Binding var iso: Double?

    private static let readingInterval: Duration = .milliseconds(250)

    func body(content: Content) -> some View {
        content.task(id: isVisible) {
            guard isVisible else {
                iso = nil
                return
            }
            while !Task.isCancelled {
                if let exposure = await model.readExposure(), !exposure.isManual, !Task.isCancelled {
                    iso = Double(exposure.iso)
                }
                try? await Task.sleep(for: Self.readingInterval)
            }
        }
    }
}
