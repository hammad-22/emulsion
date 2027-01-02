import SwiftUI
import UIKit

/// Keeps the app running after it is left, for as long as iOS allows, so photos already taken are saved.
@MainActor
enum BackgroundTime {
    /// Asks as soon as `isNeeded` turns true: asking only once the app is in the background can be too late.
    static func hold(while isNeeded: @escaping @MainActor @Sendable () -> Bool) async {
        var task = UIBackgroundTaskIdentifier.invalid
        func end() {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        for await isNeeded in Observations(isNeeded) {
            if isNeeded, task == .invalid {
                // iOS ends an app that still holds the task when its time is up.
                task = UIApplication.shared.beginBackgroundTask(withName: "Save photos") { end() }
            } else if !isNeeded, task != .invalid {
                end()
            }
        }
        if task != .invalid { end() }
    }
}
