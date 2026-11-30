import EmulsionUI
import SwiftUI

extension FilmLabLayout {
    /// Tint of the zoom highlight over the live preview.
    static let selectedFill = 0.25
    /// Camera controls stop growing here, like the system Camera; see Apps/iOS/AGENTS.md.
    static let largestCameraTextSize = DynamicTypeSize.accessibility1
    static let cameraControlFade = Animation.easeInOut(duration: 0.2)
}
