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

        /// An interrupted session isn't running, but restarts after the interruption unless it is told to stop.
        @Test func stoppingAnInterruptedCameraCancelsItsRestart() async {
            nonisolated(unsafe) let session = SessionStub(supportsMultitasking: false)
            #expect(!session.isRunning)
            await AVCameraSource(session: session).stop()
            #expect(session.calls == [.stop])
        }
    }

    private final class SessionStub: AVCaptureSession {
        enum Call { case enableMultitasking, disableMultitasking, start, stop }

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
        override func stopRunning() { calls.append(.stop) }
    }
#endif
