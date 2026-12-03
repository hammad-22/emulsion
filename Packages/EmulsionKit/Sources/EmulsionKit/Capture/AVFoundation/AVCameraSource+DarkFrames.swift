#if os(iOS)
    import AVFoundation

    /// Dark Bayer RAW frames right after the main shot (MOV-158). Untested on a device; every rule below is from
    /// AVCapturePhotoOutput.h and AVCaptureDevice.h. See Packages/EmulsionKit/NOTES.md, "HighlightBracket".
    extension AVCameraSource {
        /// Nanoseconds: finer than any device's shortest exposure.
        private static let exposureTimescale: CMTimeScale = 1_000_000_000

        /// Bayer RAW stays listed when ProRAW is enabled: "added ... after any existing Bayer RAW formats".
        var bayerPixelFormat: OSType? {
            photoOutput.availableRawPhotoPixelFormatTypes.first(where: AVCapturePhotoOutput.isBayerRAWPixelFormat)
        }

        /// Never throws: a failure is in the report, and the main photo is kept regardless.
        func captureDarkFrames(
            _ bracket: HighlightBracket, after main: CapturedExposure
        ) async -> ([CapturedDarkFrame], HighlightCaptureReport) {
            let start = ContinuousClock.now
            guard session.isRunning, let device = input?.device, let capabilities = darkFrameCapabilities() else {
                return ([], .unavailable(.cameraNotReady, requested: bracket, main: main))
            }
            let issue = capabilities.issue(for: bracket)
            guard issue == nil || issue == .bracketTruncated, let bayer = bayerPixelFormat else {
                return ([], .unavailable(issue ?? .noBayerRAW, requested: bracket, main: main))
            }
            // Planned from the device's exposure now, which the main frame was metered with; the measurement reads both
            // frames' Exif instead. Whether a ProRAW main frame's Exif matches the streaming exposure is unverified.
            let format = device.activeFormat
            let current = DarkFramePlan.Exposure(seconds: device.exposureDuration.seconds, iso: Double(device.iso))
            let limits = DarkFramePlan.Limits(
                minSeconds: format.minExposureDuration.seconds, maxSeconds: format.maxExposureDuration.seconds,
                minISO: Double(format.minISO), maxISO: Double(format.maxISO))
            var planned = DarkFramePlan(current: current, limits: limits, requestedStops: bracket.requestedStops).frames
            if bracket.mode == .bracket { planned = Array(planned.prefix(capabilities.maxBracketedPhotoCount)) }
            let delivered: Result<[PhotoCaptureDelegate.Delivered], CameraError>
            switch bracket.mode {
            case .off: delivered = .success([])
            case .bracket: delivered = await takeBracket(planned, bayer: bayer, limits: format)
            case .singleShots: delivered = await takeSingleShots(planned, bayer: bayer, device: device)
            }
            let photos = (try? delivered.get()) ?? []
            let frames = zip(planned, photos).compactMap { plan, photo in
                photo.data.map { CapturedDarkFrame(data: $0, exposure: photo.exposure, plannedStops: plan.plannedStops) }
            }
            var finalIssue = issue
            var failure: String?
            if case .failure(let error) = delivered {
                finalIssue = .captureFailed
                failure = String(describing: error)
            } else if frames.count < planned.count {
                finalIssue = .incompleteDelivery
            }
            let report = HighlightCaptureReport(
                requested: bracket, modeUsed: frames.isEmpty ? .off : bracket.mode, issue: finalIssue, failure: failure,
                device: (current, Double(device.lensAperture)), main: main, planned: planned,
                delivered: photos.map { $0.data == nil ? nil : $0.exposure },
                addedCaptureMilliseconds: start.duration(to: .now) / .milliseconds(1))
            return (frames, report)
        }

        /// One manual-exposure bracket. Every bracketed setting is one type, count ≤ `maxBracketedCapturePhotoCount`,
        /// duration and ISO within the active format's limits; no flash, stabilization or Live Photo (all default off).
        private func takeBracket(
            _ planned: [DarkFramePlan.Frame], bayer: OSType, limits format: AVCaptureDevice.Format
        ) async -> Result<[PhotoCaptureDelegate.Delivered], CameraError> {
            let bracketed = planned.map { frame in
                AVCaptureManualExposureBracketedStillImageSettings.manualExposureSettings(
                    exposureDuration: duration(frame.exposure.seconds, within: format),
                    iso: min(max(Float(frame.exposure.iso), format.minISO), format.maxISO))
            }
            let settings = AVCapturePhotoBracketSettings(rawPixelFormatType: bayer, processedFormat: nil, bracketedSettings: bracketed)
            darkFrameSettings(settings)
            return await take(settings)
        }

        /// Plain Bayer captures with the device set to each exposure; `capture` restores the previous exposure afterwards
        /// (`restoreExposure`), also after a timeout. The viewfinder shows the dark exposure meanwhile.
        private func takeSingleShots(
            _ planned: [DarkFramePlan.Frame], bayer: OSType, device: AVCaptureDevice
        ) async -> Result<[PhotoCaptureDelegate.Delivered], CameraError> {
            var photos: [PhotoCaptureDelegate.Delivered] = []
            for frame in planned {
                // Cancelled after `DarkFrameDeadline.timeout`: the exposure is already restored, so don't darken it again.
                guard !Task.isCancelled, let applied = setCustomExposure(frame.exposure, of: device) else {
                    return .failure(.captureFailed)
                }
                for await _ in applied {}
                guard !Task.isCancelled else { return .failure(.captureFailed) }
                let settings = AVCapturePhotoSettings(rawPixelFormatType: bayer)
                darkFrameSettings(settings)
                switch await take(settings) {
                case .success(let delivered): photos += delivered
                case .failure(let error): return .failure(error)
                }
            }
            return .success(photos)
        }

        /// The exposure to restore after single-shot dark frames; nil for a bracket, which leaves the device alone.
        func exposureToRestore(for bracket: HighlightBracket) -> ExposureRestore? {
            guard bracket.mode == .singleShots, let device = input?.device else { return nil }
            let mode: ExposureRestore.Mode =
                switch device.exposureMode {
                case .locked: .locked
                case .autoExpose: .autoExpose
                case .custom: .custom
                case .continuousAutoExposure: .continuousAutoExposure
                @unknown default: .continuousAutoExposure
                }
            return ExposureRestore(
                mode: mode, exposure: DarkFramePlan.Exposure(seconds: device.exposureDuration.seconds, iso: Double(device.iso)),
                targetBias: device.exposureTargetBias)
        }

        /// A locked or custom exposure comes back at its own duration and ISO (`ExposureRestore`); waits at most
        /// `exposureRestoreTimeout` for it to apply before locking, and leaves it custom if it never does.
        func restoreExposure(to previous: ExposureRestore) async {
            guard let device = input?.device else { return }
            switch previous.action {
            case .automatic(let mode):
                let mode: AVCaptureDevice.ExposureMode = mode == .autoExpose ? .autoExpose : .continuousAutoExposure
                configure(device) { if $0.isExposureModeSupported(mode) { $0.exposureMode = mode } }
            case .custom(let exposure, let thenLock):
                guard let applied = setCustomExposure(exposure, of: device) else { return }
                guard thenLock else { break }
                let isApplied = await DarkFrameDeadline.result(within: Self.exposureRestoreTimeout) { () async -> Bool in
                    for await _ in applied {}
                    return true
                }
                if isApplied == true {
                    configure(device) { if $0.isExposureModeSupported(.locked) { $0.exposureMode = .locked } }
                }
            }
            configure(device) { $0.setExposureTargetBias(previous.targetBias, completionHandler: nil) }
        }

        /// A few frames at a dim viewfinder's slowest rate.
        private static let exposureRestoreTimeout: Duration = .seconds(1)

        /// Sets a custom exposure; the stream finishes once frames carry it (the completion handler's sync time is the
        /// first frame with it, AVCaptureDevice.h). The configuration lock is never held across a wait. Passing no
        /// aperture keeps the current one ("equivalent to ... LensApertureCurrent"). Nil when the device can't be locked.
        private func setCustomExposure(_ exposure: DarkFramePlan.Exposure, of device: AVCaptureDevice) -> AsyncStream<Void>? {
            let format = device.activeFormat
            let duration = duration(exposure.seconds, within: format)
            let iso = min(max(Float(exposure.iso), format.minISO), format.maxISO)
            do { try device.lockForConfiguration() } catch {
                logger.error("Couldn't lock the camera for a custom exposure: \(error.localizedDescription)")
                return nil
            }
            let (applied, signal) = AsyncStream<Void>.makeStream()
            device.setExposureModeCustom(duration: duration, iso: iso) { _ in signal.finish() }
            device.unlockForConfiguration()
            return applied
        }

        /// Bayer RAW must prioritize speed (AVCapturePhotoOutput.h). Hypothesis (second-hand, unverified): manual
        /// exposure is only fully respected for speed-prioritized captures. About 12 MP is enough: the measurement
        /// develops at 2048 px.
        private func darkFrameSettings(_ settings: AVCapturePhotoSettings) {
            settings.photoQualityPrioritization = .speed
            if let size = PhotoDimensions.choose(.standard, from: photoDimensions) {
                settings.maxPhotoDimensions = CMVideoDimensions(width: size.width, height: size.height)
            }
        }

        private func duration(_ seconds: Double, within format: AVCaptureDevice.Format) -> CMTime {
            let time = CMTime(seconds: seconds, preferredTimescale: Self.exposureTimescale)
            return CMTimeMinimum(CMTimeMaximum(time, format.minExposureDuration), format.maxExposureDuration)
        }
    }
#endif
