//
//  CameraController.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import CoreGraphics
import Foundation
import UIKit

/// Coordinates camera capture, external uplink frames, and local preview.
final class CameraController: CameraControlling, @unchecked Sendable {

    /// The local camera track identifier.
    private static let localVideoTrackID = "video0"

    /// The RTC media adapter.
    private let rtcManager: any RtcManaging

    /// The camera and microphone permission manager.
    private let permissionManager: any PermissionManaging

    /// The camera capture manager.
    private let captureManager: any CameraCaptureManaging
    private let microphoneRouting: MicrophoneInputRouting

    /// The model media sizing service.
    private let mediaService: any MediaServicing

    /// The camera video frame handler.
    private let videoFrameListener: MediaVideoFrameListener

    /// The camera media failure handler.
    private let errorListener: XmaxErrorListener

    /// The internal preview readiness handler.
    private var previewReadyHandler: CameraPreviewReadyHandler?

    /// The lock protecting camera, capture, and preview state.
    private let stateLock = NSLock()

    /// The active camera track.
    private var activeTrack: RealtimeVideoTrack?

    /// Identifies callbacks from the current capture on the track.
    private var captureID: UUID?

    /// The camera preview resources.
    private var preview: Preview?

    /// Whether the camera has produced a valid frame.
    private var hasCapturedFrame = false

    /// Whether a preview view is attached.
    private var isPreviewAttached = false

    private var microphone: RealtimeMicrophone = .disabled
    private var clearsPreferredMicrophone = false
    private var microphoneRoute: MicrophoneRoute?
    private var rotation: RealtimeCameraRotation = .rotation0
    private var mirror: Bool?
    private var storedWarmupMs: Int64 = 0

    /// Identifies RTC microphone capture across asynchronous route checks.
    private var microphoneCaptureID: UUID?

    /// The queue serializing changes to the camera and its capture settings.
    @MainActor private var captureUpdateTask: Task<Void, any Error>?

    /// The applied orientation used to resolve output dimensions.
    @MainActor private var appliedOrientation: CameraOrientation?

    /// Creates a camera controller with system capture and permissions.
    ///
    /// - Parameters:
    ///   - rtcManager: The RTC video and microphone adapter.
    ///   - mediaService: The model sizing service.
    ///   - videoFrameListener: The camera video frame handler.
    ///   - errorListener: The capture failure handler.
    @MainActor
    convenience init(
        rtcManager: any RtcManaging,
        mediaService: any MediaServicing = MediaService(),
        videoFrameListener: @escaping MediaVideoFrameListener,
        errorListener: @escaping XmaxErrorListener
    ) {
        self.init(
            rtcManager: rtcManager,
            permissionManager: PermissionManager(),
            mediaService: mediaService,
            captureManager: CameraCaptureManager(),
            videoFrameListener: videoFrameListener,
            errorListener: errorListener
        )
    }

    /// Creates a camera controller with the specified dependencies.
    init(
        rtcManager: any RtcManaging,
        permissionManager: any PermissionManaging,
        mediaService: any MediaServicing,
        captureManager: any CameraCaptureManaging,
        microphoneRouting: MicrophoneInputRouting = .live,
        videoFrameListener: @escaping MediaVideoFrameListener = { _ in
        },
        errorListener: @escaping XmaxErrorListener = { _ in
        }
    ) {
        self.rtcManager = rtcManager
        self.permissionManager = permissionManager
        self.mediaService = mediaService
        self.captureManager = captureManager
        self.microphoneRouting = microphoneRouting
        self.videoFrameListener = videoFrameListener
        self.errorListener = errorListener
    }

    /// The active camera track, if created.
    var currentTrack: RealtimeVideoTrack? {
        stateLock.withLock {
            activeTrack
        }
    }

    /// Whether the camera stream uses microphone input.
    var hasMicrophoneInput: Bool {
        stateLock.withLock {
            activeTrack != nil && microphone != .disabled
        }
    }

    var warmupMs: Int64 {
        stateLock.withLock { storedWarmupMs }
    }

    /// Sets a one-shot readiness handler requiring a valid frame and an attached preview.
    ///
    /// - Parameter handler: The readiness handler, or `nil` to remove it.
    func setPreviewReadyHandler(
        _ handler: CameraPreviewReadyHandler?
    ) {
        let track = stateLock.withLock {
            previewReadyHandler = handler
            return activeTrack
        }
        if let track {
            notifyPreviewReady(for: track)
        }
    }

    /// Creates and starts a local camera stream.
    ///
    /// - Parameters:
    ///   - videoFormat: The requested dimensions, frame rate, and encoding settings, subject to
    ///     model rules.
    ///   - configuration: The camera and microphone selection and capture settings.
    ///
    /// - Returns: The local camera media stream.
    ///
    /// - Throws: An error if a camera stream exists, the format is invalid, permission is denied,
    ///   or capture fails.
    func createLocalCameraStream(
        videoFormat: RealtimeVideoFormat,
        configuration: CameraInputConfiguration
    ) async throws -> RealtimeMediaStream {
        guard currentTrack == nil else {
            throw XmaxError(
                code: .invalidConfiguration,
                message: "Stop the current local camera stream before creating another one"
            )
        }

        guard configuration.warmupMs >= 0 else {
            throw XmaxError(code: .invalidConfiguration, message: "Camera warmup must be nonnegative")
        }
        let resolvedFormat = try resolveVideoFormat(videoFormat)
        try await permissionManager.ensureCameraPermission()
        if configuration.microphone != .disabled {
            try await permissionManager.ensureMicrophonePermission()
        }
        if case .device(let id) = configuration.microphone {
            try validateMicrophoneDevice(id)
        }
        let camera = try captureManager.resolveCamera(configuration.camera, frameRate: resolvedFormat.fps)
        let track = RealtimeVideoTrack(
            id: Self.localVideoTrackID,
            videoFormat: resolvedFormat,
            cameraDevice: camera
        )

        do {
            try Task.checkCancellation()
            try rtcManager.useExternalVideoSource()
            let (preview, orientation) = await MainActor.run {
                let orientation = Self.currentInterfaceOrientation()
                appliedOrientation = orientation
                return (makePreview(for: track), orientation)
            }
            stateLock.withLock {
                activeTrack = track
                self.preview = preview
                microphone = configuration.microphone
                rotation = configuration.rotation
                mirror = configuration.mirror
                storedWarmupMs = configuration.warmupMs
                hasCapturedFrame = false
                isPreviewAttached = false
            }

            try await startCapture(for: track, camera: camera, videoFormat: resolvedFormat, orientation: orientation)

            try Task.checkCancellation()
            return RealtimeMediaStream(
                id: StreamID.local.rawValue,
                videoTrack: track
            )
        } catch {
            await stopLocalCameraStream()
            throw XmaxError.from(error)
        }
    }

    /// Starts configured microphone capture without local audio playback.
    /// - Throws: An error if RTC audio configuration or microphone capture fails.
    func startMicrophoneCapture() throws {
        try stateLock.withLock {
            guard activeTrack != nil, microphone != .disabled, microphoneCaptureID == nil else {
                return
            }

            if case .device(let id) = microphone {
                microphoneRoute = MicrophoneRoute(deviceID: id, appPreferredID: microphoneRouting.preferredID())
            } else if clearsPreferredMicrophone {
                microphoneRoute = MicrophoneRoute(deviceID: nil, appPreferredID: microphoneRouting.preferredID())
            }
            // Keep capture eligible for cleanup if startup fails after enabling audio.
            microphoneCaptureID = UUID()
            try rtcManager.startAudioCapture()
            if let microphoneRoute {
                try microphoneRouting.setPreferredID(microphoneRoute.deviceID)
            }
        }
    }

    func waitForMicrophoneInput() async throws {
        let current = try stateLock.withLock { () -> (UUID, MicrophoneRoute)? in
            guard let microphoneCaptureID, let microphoneRoute else { return nil }
            if microphoneRouting.preferredID() != microphoneRoute.deviceID {
                try microphoneRouting.setPreferredID(microphoneRoute.deviceID)
            }
            return (microphoneCaptureID, microphoneRoute)
        }
        if let (captureID, route) = current {
            try await confirmMicrophoneInput(route.deviceID, captureID: captureID)
        }
    }

    /// Saves an input for later or changes the input of the running RTC capture.
    func switchMicrophone(deviceId: String?) async throws {
        let selection = deviceId.map { RealtimeMicrophone.device(id: $0) } ?? .systemDefault
        var previous: MicrophoneSwitch?
        do {
            let captureID = try stateLock.withLock { () -> UUID? in
                try Task.checkCancellation()
                guard activeTrack != nil else {
                    throw XmaxError(code: .invalidConfiguration, message: "Camera preview is not started")
                }
                guard microphone != .disabled else {
                    throw XmaxError(
                        code: .invalidConfiguration,
                        message: "Microphone capture is disabled for this camera stream"
                    )
                }
                guard microphone != selection else { return nil }
                if let deviceId {
                    try validateMicrophoneDevice(deviceId)
                }

                guard let microphoneCaptureID else {
                    microphone = selection
                    clearsPreferredMicrophone = deviceId == nil
                    return nil
                }

                let preferredID = microphoneRouting.preferredID()
                previous = MicrophoneSwitch(
                    captureID: microphoneCaptureID,
                    preferredID: preferredID,
                    route: microphoneRoute
                )
                let appPreferredID: String?
                if let microphoneRoute, microphoneRoute.deviceID == preferredID {
                    appPreferredID = microphoneRoute.appPreferredID
                } else {
                    appPreferredID = preferredID
                }
                microphoneRoute = MicrophoneRoute(deviceID: deviceId, appPreferredID: appPreferredID)
                try microphoneRouting.setPreferredID(deviceId)
                return microphoneCaptureID
            }

            guard let captureID else { return }
            try await confirmMicrophoneInput(deviceId, captureID: captureID)
            try stateLock.withLock {
                try Task.checkCancellation()
                guard microphoneCaptureID == captureID else { throw CancellationError() }
                microphone = selection
                clearsPreferredMicrophone = deviceId == nil
            }
        } catch {
            if let previous {
                // Restore the input even if the caller cancelled the switch.
                let restoration = Task { try await restoreMicrophoneInput(previous) }
                do {
                    try await restoration.value
                } catch {
                    if stateLock.withLock({ microphoneCaptureID == previous.captureID }) {
                        errorListener(XmaxError.from(error))
                    }
                }
            }
            throw error
        }
    }

    /// Stops microphone capture while retaining its configuration.
    /// - Throws: An error if RTC microphone capture cannot stop.
    func stopMicrophoneCapture() throws {
        try stateLock.withLock {
            let restoreRoute = Result {
                if let route = microphoneRoute, microphoneRouting.preferredID() == route.deviceID {
                    let previous = route.appPreferredID.flatMap { id in
                        microphoneRouting.availableIDs().contains(id) ? id : nil
                    }
                    try microphoneRouting.setPreferredID(previous)
                }
                microphoneRoute = nil
            }
            if microphoneCaptureID != nil {
                try rtcManager.stopAudioCapture()
                microphoneCaptureID = nil
            }
            try restoreRoute.get()
        }
    }

    /// Stops camera and microphone capture and releases preview resources.
    func stopLocalCameraStream() async {
        do {
            try stopMicrophoneCapture()
        } catch {
            XmaxLogger.realtime.error(
                message: """
                    停止麦克风采集失败 (Failed to Stop Microphone Capture)
                    └─ \(XmaxLogger.localized("原因：", "Reason: "))\((error as NSError).localizedDescription)
                    """
            )
        }

        let resources = stateLock.withLock {
            let resources = (activeTrack, preview)
            activeTrack = nil
            captureID = nil
            preview = nil
            previewReadyHandler = nil
            microphone = .disabled
            clearsPreferredMicrophone = false
            microphoneRoute = nil
            rotation = .rotation0
            mirror = nil
            storedWarmupMs = 0
            microphoneCaptureID = nil
            hasCapturedFrame = false
            isPreviewAttached = false
            return resources
        }

        await captureManager.stop()
        resources.1?.dispatcher.reset()
        await MainActor.run {
            appliedOrientation = nil
            captureUpdateTask = nil
            if let track = resources.0 {
                VideoRenderRegistry.unregister(track)
            }
            resources.1?.presenter.clear()
        }
    }

    /// Switches to the selected camera while retaining the video track and preview binding.
    /// - Parameter selection: The target camera position or device ID.
    /// - Returns: The local stream with the updated camera device.
    func switchCamera(_ selection: RealtimeCamera) async throws -> RealtimeMediaStream {
        let track = try requireTrack()
        try await updateCapture(for: track) { [self] format in
            guard let currentCamera = track.cameraDevice else { throw Self.inactiveTrackError }
            guard selection != .device(id: currentCamera.id) else { return }

            let camera = try captureManager.resolveCamera(selection, frameRate: format.fps)
            try await replaceCapture(for: track, camera: camera, videoFormat: format)
        }
        return RealtimeMediaStream(id: StreamID.local.rawValue, videoTrack: track)
    }

    /// Applies the correction between frames and clears any pending preview frame at the old angle.
    func setCameraRotation(rotation: RealtimeCameraRotation) async throws {
        let track = try requireTrack()
        try await updateCapture(for: track) { [self] _ in
            guard stateLock.withLock({ self.rotation != rotation }) else { return }
            try await captureManager.setRotation(rotation) { [self] in
                stateLock.withLock {
                    guard activeTrack === track else { return }
                    preview?.dispatcher.reset()
                    self.rotation = rotation
                }
            }
        }
    }

    /// Updates capture orientation and track dimensions for the window.
    /// - Parameter orientation: The requested window orientation.
    /// - Throws: An error if the model rejects the dimensions or capture configuration fails.
    func updateOrientation(
        _ orientation: CameraOrientation
    ) async throws {
        guard let track = currentTrack else { return }
        try await updateCapture(for: track) { [self] current in
            var requested = current
            if let appliedOrientation, orientation.isLandscape != appliedOrientation.isLandscape {
                requested = current.resized(width: current.height, height: current.width)
            }

            let resolved = try resolveVideoFormat(requested)
            try await captureManager.updateOrientation(
                orientation,
                videoFormat: VideoFormat(width: resolved.width, height: resolved.height, pixelFormat: .nv12)
            )
            try stateLock.withLock {
                guard activeTrack === track else { throw Self.inactiveTrackError }
                preview?.dispatcher.reset()
                track.updateVideoFormat(resolved)
            }
            appliedOrientation = orientation
        }
    }

    /// Updates the camera format and waits for its first frame on the existing track.
    /// - Parameter videoFormat: The supported dimensions, capture frame rate, and encoding
    ///   settings.
    /// - Throws: An error if capture is inactive, the format is invalid, or configuration fails.
    func updateVideoFormat(
        _ videoFormat: RealtimeVideoFormat
    ) async throws {
        let track = try requireTrack()
        try await updateCapture(for: track) { [self] current in
            let resolved = try resolveVideoFormat(videoFormat)
            guard resolved != current else { return }
            guard let camera = track.cameraDevice else { throw Self.inactiveTrackError }
            try await replaceCapture(for: track, camera: camera, videoFormat: resolved)
        }
    }
}

private extension CameraController {

    /// The input preference applied by the SDK and the app preference it replaced.
    struct MicrophoneRoute {
        let deviceID: String?
        let appPreferredID: String?
    }

    /// The route to restore if a live microphone switch fails.
    struct MicrophoneSwitch {
        let captureID: UUID
        let preferredID: String?
        let route: MicrophoneRoute?
    }

    func validateMicrophoneDevice(_ id: String) throws {
        guard microphoneRouting.availableIDs().contains(id) else {
            throw XmaxError(code: .invalidConfiguration, message: "The selected microphone is unavailable")
        }
    }

    func confirmMicrophoneInput(_ deviceID: String?, captureID: UUID) async throws {
        for _ in 0..<50 {
            try Task.checkCancellation()
            let isActive = try stateLock.withLock {
                guard microphoneCaptureID == captureID else { throw CancellationError() }
                guard let activeID = microphoneRouting.activeID() else { return false }
                if let deviceID { return activeID == deviceID }
                return microphoneRouting.preferredID() == nil
            }
            if isActive { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw XmaxError(code: .mediaError, message: "The selected microphone did not become active")
    }

    func restoreMicrophoneInput(_ previous: MicrophoneSwitch) async throws {
        let restored = try stateLock.withLock {
            guard microphoneCaptureID == previous.captureID else { return false }
            try microphoneRouting.setPreferredID(previous.preferredID)
            microphoneRoute = previous.route
            return true
        }
        if restored {
            try await confirmMicrophoneInput(previous.preferredID, captureID: previous.captureID)
        }
    }

    func requireTrack() throws -> RealtimeVideoTrack {
        guard let track = currentTrack else {
            throw XmaxError(
                code: .invalidConfiguration,
                message: "Camera preview is not started"
            )
        }
        return track
    }

    /// Applies capture updates in submission order with the latest format for the same track.
    @MainActor
    func updateCapture(
        for track: RealtimeVideoTrack,
        _ update: @escaping @MainActor @Sendable (RealtimeVideoFormat) async throws -> Void
    ) async throws {
        let previous = captureUpdateTask
        let task = Task { @MainActor [self] in
            _ = try? await previous?.value
            try Task.checkCancellation()
            guard currentTrack === track, let current = track.videoFormat else {
                throw Self.inactiveTrackError
            }
            try await update(current)
        }

        captureUpdateTask = task
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Starts the requested device and format, and restores the previous capture on failure.
    @MainActor
    func replaceCapture(
        for track: RealtimeVideoTrack,
        camera: CameraDevice,
        videoFormat: RealtimeVideoFormat
    ) async throws {
        guard let previousCamera = track.cameraDevice, let previousFormat = track.videoFormat else {
            throw Self.inactiveTrackError
        }
        let orientation = appliedOrientation ?? Self.currentInterfaceOrientation()
        try Task.checkCancellation()
        await stopCapture(for: track)
        do {
            try await startCapture(for: track, camera: camera, videoFormat: videoFormat, orientation: orientation)
            try stateLock.withLock {
                try Task.checkCancellation()
                guard activeTrack === track else { throw Self.inactiveTrackError }
                track.updateCameraDevice(camera)
                track.updateVideoFormat(videoFormat)
            }
        } catch {
            let updateError = error
            // Restore capture even if the caller cancelled the replacement.
            let restoration = Task {
                await stopCapture(for: track)
                try await startCapture(
                    for: track,
                    camera: previousCamera,
                    videoFormat: previousFormat,
                    orientation: orientation
                )
            }
            do {
                try await restoration.value
            } catch {
                if currentTrack === track {
                    errorListener(XmaxError.from(error))
                }
            }
            throw updateError
        }
    }

    /// Stops the capture owned by a track and drops any pending preview frame from it.
    func stopCapture(for track: RealtimeVideoTrack) async {
        let shouldStop = stateLock.withLock {
            guard activeTrack === track else { return false }
            captureID = nil
            preview?.dispatcher.reset()
            return true
        }
        if shouldStop {
            await captureManager.stop()
        }
    }

    /// Starts the requested camera with the track's existing preview settings.
    func startCapture(
        for track: RealtimeVideoTrack,
        camera: CameraDevice,
        videoFormat: RealtimeVideoFormat,
        orientation: CameraOrientation
    ) async throws {
        try Task.checkCancellation()
        let output = try VideoFormat(width: videoFormat.width, height: videoFormat.height, pixelFormat: .nv12)
        let captureID = UUID()
        let (preview, rotation, mirrored) = try stateLock.withLock {
            guard activeTrack === track, let preview = self.preview else {
                throw Self.inactiveTrackError
            }
            self.captureID = captureID
            return (preview, self.rotation, mirror ?? (camera.position == .front))
        }

        try await captureManager.start(
            videoFormat: output,
            frameRate: videoFormat.fps,
            camera: camera,
            orientation: orientation,
            rotation: rotation,
            mirrored: mirrored,
            frameListener: { [weak self] frame in
                try self?.handleFrame(frame, track: track, preview: preview, captureID: captureID)
            },
            errorListener: { [weak self] error in
                guard let self, stateLock.withLock({ self.captureID == captureID }) else { return }
                errorListener(error)
            }
        )
    }

    static var inactiveTrackError: XmaxError {
        XmaxError(code: .cancelled, message: "Camera stream is no longer active")
    }

    /// The camera preview presenter and dispatcher.
    struct Preview: Sendable {

        /// The presenter for camera frames.
        let presenter: DecodedVideoPreviewPresenter

        /// The dispatcher delivering the latest frame to the main actor.
        let dispatcher: DecodedVideoPreviewDispatcher
    }

    /// Registers preview rendering for a camera track.
    ///
    /// - Parameters:
    ///   - track: The local camera track.
    ///
    /// - Returns: The resources for subsequent preview delivery and cleanup.
    @MainActor
    func makePreview(
        for track: RealtimeVideoTrack
    ) -> Preview {
        let presenter = DecodedVideoPreviewPresenter()
        let preview = Preview(
            presenter: presenter,
            dispatcher: DecodedVideoPreviewDispatcher(presenter: presenter)
        )

        VideoRenderRegistry.register(
            track,
            binding: VideoRenderBinding(
                attachHandler: { [weak self] view, contentMode in
                    guard let videoView = view as? XmaxRealtimeVideoView else {
                        throw XmaxError(
                            code: .invalidConfiguration,
                            message: "Camera tracks require an XmaxRealtimeVideoView"
                        )
                    }

                    presenter.attach(
                        to: videoView,
                        contentMode: contentMode
                    )
                    self?.stateLock.withLock {
                        self?.isPreviewAttached = true
                    }

                    self?.notifyPreviewReady(for: track)
                },
                detachHandler: { [weak self] view in
                    if let videoView = view as? XmaxRealtimeVideoView {
                        presenter.detach(from: videoView)
                    }
                    self?.stateLock.withLock {
                        self?.isPreviewAttached = false
                    }
                }
            )
        )
        return preview
    }

    @MainActor
    static func currentInterfaceOrientation() -> CameraOrientation {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        return switch scene?.interfaceOrientation {
        case .portraitUpsideDown: .portraitUpsideDown
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        default: .portrait
        }
    }

    /// Delivers a current camera frame to preview and the media listener.
    ///
    /// - Parameters:
    ///   - frame: The oriented and resized capture frame.
    ///   - track: The camera track producing the frame.
    ///   - preview: The track's preview resources.
    ///   - captureID: The capture producing the frame.
    ///
    /// - Throws: An error if the frame listener fails.
    func handleFrame(
        _ frame: VideoFrame,
        track: RealtimeVideoTrack,
        preview: Preview,
        captureID: UUID
    ) throws {
        let accepted = try stateLock.withLock {
            guard activeTrack === track, self.captureID == captureID else {
                return false
            }
            preview.dispatcher.enqueue(frame)
            hasCapturedFrame = true
            try videoFrameListener(frame)
            return true
        }
        if accepted {
            notifyPreviewReady(for: track)
        }
    }

    /// Notifies readiness once a valid frame and attached preview are available.
    ///
    /// - Parameter track: The camera track whose validity is checked.
    func notifyPreviewReady(
        for track: RealtimeVideoTrack
    ) {
        let shouldNotify = stateLock.withLock {
            activeTrack === track && hasCapturedFrame && isPreviewAttached
                && previewReadyHandler != nil
        }
        guard shouldNotify else {
            return
        }

        Task { @MainActor [weak self] in
            guard let self else {
                return
            }

            let handler = stateLock.withLock { () -> CameraPreviewReadyHandler? in
                guard activeTrack === track, hasCapturedFrame, isPreviewAttached else {
                    return nil
                }
                let handler = previewReadyHandler
                previewReadyHandler = nil
                return handler
            }

            handler? { [weak self] in
                guard let self else {
                    return false
                }
                return stateLock.withLock {
                    activeTrack === track
                }
            }
        }
    }

    /// Resolves camera output according to model sizing rules.
    ///
    /// - Parameter videoFormat: The requested camera format.
    ///
    /// - Returns: The output format retaining frame rate and encoding settings.
    ///
    /// - Throws: An error if the format is invalid or unsupported by the model.
    func resolveVideoFormat(
        _ videoFormat: RealtimeVideoFormat
    ) throws -> RealtimeVideoFormat {
        try videoFormat.validateForGeneration()
        let resolvedMediaSize = try mediaService.resolveMediaSize(
            CGSize(
                width: videoFormat.width,
                height: videoFormat.height
            ),
            source: .camera
        )
        let resolvedFormat = videoFormat.resized(
            width: Int(resolvedMediaSize.width),
            height: Int(resolvedMediaSize.height)
        )
        try resolvedFormat.validate()
        return resolvedFormat
    }
}
