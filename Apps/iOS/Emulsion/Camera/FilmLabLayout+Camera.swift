import EmulsionUI
import SwiftUI

extension FilmLabLayout {
    /// Artistic fill behind a selected lens or recipe; a bolder label marks selection too.
    static let selectedFill = 0.25
    /// Camera controls stop growing here, like the system Camera; see Apps/iOS/AGENTS.md.
    static let largestCameraTextSize = DynamicTypeSize.accessibility1
    static let cameraControlFade = Animation.easeInOut(duration: 0.2)
}
