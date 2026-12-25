#if os(iOS)
    import AVFoundation
    import Testing

    @testable import EmulsionKit

    struct MultitaskingCameraTests {
        @Test func aSessionThatSupportsItIsAllowedBesideOtherAppsBeforeItStarts() {
            let session = SessionStub(supportsMultitasking: true)
            session.startRunningBesideOtherApps()
            #expect(session.calls == [.enableMultitasking, .start])
        }

        /// AVFoundation raises when access is set on a session that doesn't support it.
        @Test func aSessionThatDoesNotSupportItOnlyStarts() {
            let session = SessionStub(supportsMultitasking: false)
            session.startRunningBesideOtherApps()
            #expect(session.calls == [.start])
        }
    }

    private final class SessionStub: AVCaptureSession {
        enum Call { case enableMultitasking, disableMultitasking, start }

        private(set) var calls: [Call] = []
        private let supportsMultitasking: Bool

        init(supportsMultitasking: Bool) {
            self.supportsMultitasking = supportsMultitasking
            super.init()
        }

        override var isMultitaskingCameraAccessSupported: Bool { supportsMultitasking }
        override var isMultitaskingCameraAccessEnabled: Bool {
            get { calls.contains(.enableMultitasking) }
            set { calls.append(newValue ? .enableMultitasking : .disableMultitasking) }
        }
        override func startRunning() { calls.append(.start) }
    }
#endif
