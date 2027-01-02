#if os(iOS)
    import AVFoundation

    extension AVCameraSource {
        func authorize() async throws(CameraError) {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: return
            case .notDetermined: if await AVCaptureDevice.requestAccess(for: .video) { return }
            case .restricted: throw .restricted
            default: break
            }
            throw .notAuthorized
        }

        func configure() throws(CameraError) {
            guard !isConfigured else { return }
            let rear = AVCaptureDevice.devices(AVCaptureDevice.DeviceType.rearLenses, at: .back)
            deviceGroups = ([rear] + AVCaptureDevice.frontCameras.map { [$0] }).compactMap { group in
                let lenses = group.compactMap { device in CameraLens(device.deviceType).map { ($0, device) } }
                return lenses.isEmpty ? nil : Dictionary(lenses, uniquingKeysWith: { first, _ in first })
            }
            guard let preferred = deviceGroups.first else { throw .unavailable }
            devices = preferred

            session.beginConfiguration()
            defer { session.commitConfiguration() }
            session.sessionPreset = .photo
            // Native full-range YCbCr, which Core Image reads directly; BGRA only if a device lacks it.
            let yCbCr = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            let format = videoOutput.availableVideoPixelFormatTypes.contains(yCbCr) ? yCbCr : kCVPixelFormatType_32BGRA
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(frameDelivery, queue: frameQueue)
            guard session.canAddOutput(photoOutput), session.canAddOutput(videoOutput) else { throw .unavailable }
            session.addOutput(photoOutput)
            session.addOutput(videoOutput)
            photoOutput.maxPhotoQualityPrioritization = .quality
            isConfigured = true
        }

        func use(_ requested: CameraLens, zoomFactor: Double = 1) throws(CameraError) {
            let lens = devices[requested] == nil ? Self.defaultLens(of: devices) : requested
            guard let device = devices[lens] else { throw .unavailable }
            if input?.device == device {
                try setZoom(zoomFactor, on: device)
                return
            }
            let newInput: AVCaptureDeviceInput
            do { newInput = try AVCaptureDeviceInput(device: device) } catch { throw .unavailable }
            let previous = input
            guard swapInput(from: previous, to: newInput) else {
                if let previous { follow(previous.device) }
                throw .unavailable
            }
            do {
                try configureRAW(for: device)
                try setZoom(zoomFactor, on: device)
                if device.exposureMode == .custom { configure(device) { try? restoreAutomaticExposure(on: $0) } }
            } catch {
                rawPixelFormat = nil
                restore(previous, replacing: newInput)
                throw error
            }
            self.lens = lens
            follow(device)
        }

        /// Wide, or a front camera's only lens.
        static func defaultLens(of group: [CameraLens: AVCaptureDevice]) -> CameraLens {
            group[.wide] == nil ? group.keys.first ?? .wide : .wide
        }

        private func setZoom(_ zoomFactor: Double, on device: AVCaptureDevice) throws(CameraError) {
            let factor = CGFloat(zoomFactor)
            do { try device.lockForConfiguration() } catch { throw .unavailable }
            defer { device.unlockForConfiguration() }
            // AVCapturePhotoOutput requires 1× for Bayer RAW.
            guard factor == 1 || (rawFormat == .proRAW && device.nativeZoomStops.contains(factor)) else { throw .unavailable }
            guard factor != device.videoZoomFactor else { return }
            device.videoZoomFactor = factor
        }

        private func restore(_ previous: AVCaptureDeviceInput?, replacing failed: AVCaptureDeviceInput) {
            if let previous, swapInput(from: failed, to: previous), (try? configureRAW(for: previous.device)) != nil {
                follow(previous.device)
                return
            }
            session.beginConfiguration()
            if let input { session.removeInput(input) }
            session.commitConfiguration()
            input = nil
        }

        private func swapInput(from old: AVCaptureDeviceInput?, to new: AVCaptureDeviceInput) -> Bool {
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            // Adding an input resets its device's frame durations (AVCaptureDevice.h); `follow` lowers them again.
            throttledRate = nil
            if let old { session.removeInput(old) }
            guard session.canAddInput(new) else {
                if let old { session.addInput(old) }
                input = old
                return false
            }
            session.addInput(new)
            // Frames stay in sensor orientation and carry their rotation (`CameraFrame`).
            if let connection = videoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(0) {
                connection.videoRotationAngle = 0
            }
            // The viewfinder mirrors by direction, not by the camera's position (`CameraDirections`).
            for output in [videoOutput, photoOutput] {
                guard let connection = output.connection(with: .video), connection.isVideoMirroringSupported else { continue }
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
            input = new
            return true
        }

        /// ProRAW must be enabled after the input is added: RAW formats need a video source.
        private func configureRAW(for device: AVCaptureDevice) throws(CameraError) {
            if photoOutput.isAppleProRAWSupported { photoOutput.isAppleProRAWEnabled = true }
            let formats = photoOutput.availableRawPhotoPixelFormatTypes
            let proRAW = formats.first(where: AVCapturePhotoOutput.isAppleProRAWPixelFormat)
            let bayer = formats.first(where: AVCapturePhotoOutput.isBayerRAWPixelFormat)
            rawFormat = try RAWFormat.preferred(proRAWAvailable: proRAW != nil, bayerAvailable: bayer != nil)
            rawPixelFormat = rawFormat == .proRAW ? proRAW : bayer
            rawPixelFormats = [.proRAW: proRAW, .bayer: bayer].compactMapValues { $0 }
            photoDimensions = device.activeFormat.supportedMaxPhotoDimensions.map { PhotoDimensions(width: $0.width, height: $0.height) }
            if let largest = PhotoDimensions.choose(.full, from: photoDimensions) {
                photoOutput.maxPhotoDimensions = CMVideoDimensions(width: largest.width, height: largest.height)
            }
            overlapCaptures()
        }

        /// Lets a photo be taken while the one before it is processed, where the session supports it; it reverts when a new
        /// input doesn't (AVCapturePhotoOutput.h). Fast capture prioritization stays off: it lowers the quality asked for.
        private func overlapCaptures() {
            guard photoOutput.isResponsiveCaptureSupported, !photoOutput.isResponsiveCaptureEnabled else { return }
            session.beginConfiguration()
            photoOutput.isResponsiveCaptureEnabled = true
            session.commitConfiguration()
        }
    }

    extension AVCaptureSession {
        /// Multitasking access only takes effect if set before the start. See Packages/EmulsionKit/NOTES.md, "AVCameraSource".
        func startRunningBesideOtherApps() {
            if isMultitaskingCameraAccessSupported { isMultitaskingCameraAccessEnabled = true }
            startRunning()
        }
    }
#endif
