#if os(iOS)
    import AVFoundation
    import Testing

    @testable import EmulsionKit

    struct MultitaskingCameraTests {
        @Test func aSessionThatSupportsItKeepsRunningBesideOtherApps() {
            let session = SessionStub(supportsMultitasking: true)
            session.keepRunningBesideOtherApps()
            #expect(session.isMultitaskingCameraAccessEnabled)
        }

        /// AVFoundation raises when the property is set on a session that doesn't support it.
        @Test func aSessionThatDoesNotSupportItIsLeftAlone() {
            let session = SessionStub(supportsMultitasking: false)
            session.keepRunningBesideOtherApps()
            #expect(session.timesSet == 0)
        }
    }

    private final class SessionStub: AVCaptureSession {
        private let supportsMultitasking: Bool
        private var isEnabled = false
        private(set) var timesSet = 0

        init(supportsMultitasking: Bool) {
            self.supportsMultitasking = supportsMultitasking
            super.init()
        }

        override var isMultitaskingCameraAccessSupported: Bool { supportsMultitasking }
        override var isMultitaskingCameraAccessEnabled: Bool {
            get { isEnabled }
            set {
                isEnabled = newValue
                timesSet += 1
            }
        }
    }
#endif
