//
//  MediaController.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import Foundation

/// Coordinates local media ownership and the RTC engine lifecycle.
actor MediaController: MediaControlling {

    // MARK: - Dependencies

    /// The adapter for local input and media frame delivery.
    private let rtcManager: any RtcManaging

    /// The camera and preview controller.
    private let cameraController: any CameraControlling

    /// The image and preview controller.
    private let imageController: (any ImageControlling)?

    /// The trajectory coordinate and delivery controller.
    private let interactionController: any InteractionControlling

    /// The video file input and playback controller.
    private let videoController: (any VideoControlling)?

    /// The external video and preview controller.
    private let externalController: (any ExternalVideoControlling)?

    // MARK: - State

    /// The active media source and its validity.
    private var activeSource: ActiveLocalMediaSource?

    /// Whether a failed replacement left the RTC engine held by the room alone.
    private var hasRetainedEngine = false

    /// The pending media creation operation.
    private var mediaOperation: LocalMediaOperation?

    /// The pending media stop operation.
    private var stopOperation: LocalMediaStopOperation?

    /// Creates the camera, image, video, and interaction components.
    ///
    /// - Parameters:
    ///   - rtcManager: The RTC engine and media adapter.
    ///   - mediaService: The model media sizing service.
    ///   - videoFrameListener: The local video frame handler.
    ///   - audioFrameListener: The local audio frame handler.
    ///   - errorListener: The runtime media failure handler.
    ///   - interactionListener: The video interaction coordinate handler.
    @MainActor
    init(
        rtcManager: any RtcManaging,
        mediaService: any MediaServicing = MediaService(),
        videoFrameListener: @escaping MediaVideoFrameListener,
        audioFrameListener: @escaping MediaAudioFrameListener,
        errorListener: @escaping XmaxErrorListener,
        interactionListener: @escaping InteractionListener
    ) {
        self.rtcManager = rtcManager

        cameraController = CameraController(
            rtcManager: rtcManager,
            mediaService: mediaService,
            videoFrameListener: videoFrameListener,
            errorListener: errorListener
        )

        imageController = ImageController(
            rtcManager: rtcManager,
            mediaService: mediaService,
            frameListener: videoFrameListener
        )

        interactionController = InteractionController(
            listener: interactionListener
        )

        videoController = VideoController(
            rtcManager: rtcManager,
            mediaService: mediaService,
            videoFrameListener: videoFrameListener,
            audioFrameListener: audioFrameListener,
            errorListener: errorListener
        )

        externalController = ExternalVideoController(
            rtcManager: rtcManager,
            mediaService: mediaService,
            videoFrameListener: videoFrameListener,
            audioFrameListener: audioFrameListener,
            errorListener: errorListener
        )
    }

    /// Creates a media controller with the specified components.
    ///
    /// - Parameters:
    ///   - rtcManager: The RTC engine and media adapter.
    ///   - cameraController: The camera controller.
    ///   - imageController: The image controller, or `nil` to omit image input.
    ///   - interactionListener: The video interaction coordinate handler.
    ///   - videoController: The video controller, or `nil` to omit video file input.
    ///   - externalController: The external controller, or `nil` to omit external video input.
    init(
        rtcManager: any RtcManaging,
        cameraController: any CameraControlling,
        imageController: (any ImageControlling)? = nil,
        interactionListener: @escaping InteractionListener = { _, _ in
        },
        videoController: (any VideoControlling)? = nil,
        externalController: (any ExternalVideoControlling)? = nil
    ) {
        self.rtcManager = rtcManager
        self.cameraController = cameraController
        self.imageController = imageController
        interactionController = InteractionController(
            listener: interactionListener
        )
        self.videoController = videoController
        self.externalController = externalController
    }

    /// The active video track, if a local source exists.
    var currentTrack: RealtimeVideoTrack? {
        guard let activeSource else {
            return nil
        }
        return currentTrack(for: activeSource.kind)
    }

    /// The current video format, if a track exists.
    var currentVideoFormat: RealtimeVideoFormat? {
        currentTrack?.videoFormat
    }

    /// Whether the source includes SDK-managed audio.
    var hasAudio: Bool {
        switch activeSource?.kind {
        case .camera:
            return cameraController.hasMicrophoneInput
        case .video:
            return videoController?.hasAudio ?? false
        case .external:
            return externalController?.hasAudio ?? false
        default:
            return false
        }
    }

    /// The local video file preview volume.
    var localAudioVolume: Float {
        get async {
            guard let videoController else {
                return LocalAudioPreviewPlayer.defaultVolume
            }
            return await videoController.localAudioVolume
        }
    }

    /// Sets a one-shot camera readiness handler.
    ///
    /// - Parameter handler: The handler called after a valid frame and preview binding, or `nil` to
    ///   remove it.
    func setCameraPreviewReadyHandler(
        _ handler: CameraPreviewReadyHandler?
    ) {
        cameraController.setPreviewReadyHandler(handler)
    }

    /// Starts accepting interactions for a generation task.
    ///
    /// - Parameters:
    ///   - taskID: The generation task identifier.
    ///   - videoFormat: The resolved local media format.
    func startInteraction(
        taskID: String,
        videoFormat: RealtimeVideoFormat
    ) async {
        await interactionController.startInteraction(
            taskID: taskID,
            videoFormat: videoFormat
        )
    }

    /// Stops accepting interactions and clears the task.
    func stopInteraction() async {
        await interactionController.stopInteraction()
    }

    /// Submits a touch trajectory.
    ///
    /// - Parameter frame: The view trajectory and viewport dimensions.
    func submitInteraction(
        _ frame: InteractionFrame
    ) async {
        await interactionController.submitInteraction(frame)
    }

    /// Creates a camera stream and starts local preview.
    ///
    /// - Parameters:
    ///   - videoFormat: The requested camera video format.
    ///   - configuration: The camera and microphone selection and capture settings.
    ///   - replacingExistingSource: Whether an open room's input may be replaced.
    ///
    /// - Returns: The local camera media stream.
    ///
    /// - Throws: An error if camera permission, RTC initialization, or capture startup fails; an
    ///   existing active media source also prevents creation.
    func createLocalCameraStream(
        videoFormat: RealtimeVideoFormat,
        configuration: CameraInputConfiguration,
        replacingExistingSource: Bool
    ) async throws -> RealtimeMediaStream {
        try await createSource(kind: .camera, replacingExistingSource: replacingExistingSource) {
            try await self.cameraController.createLocalCameraStream(
                videoFormat: videoFormat,
                configuration: configuration
            )
        }
    }

    var cameraWarmupMs: Int64 {
        activeSource?.kind == .camera ? cameraController.warmupMs : 0
    }

    /// Starts microphone capture for a configured camera source.
    ///
    /// - Throws: An error if the operation is cancelled or RTC audio capture cannot start.
    func startMicrophoneCapture() throws {
        try Task.checkCancellation()
        guard activeSource?.kind == .camera else {
            return
        }
        try cameraController.startMicrophoneCapture()
    }

    func waitForMicrophoneInput() async throws {
        guard activeSource?.kind == .camera else { return }
        try await cameraController.waitForMicrophoneInput()
    }

    /// Stops microphone capture while retaining camera preview and configuration.
    ///
    /// - Throws: An error if RTC audio capture cannot stop.
    func stopMicrophoneCapture() throws {
        guard activeSource?.kind == .camera else {
            return
        }
        try cameraController.stopMicrophoneCapture()
    }

    /// Creates a local image stream from encoded data.
    ///
    /// - Parameters:
    ///   - imageData: Encoded image data, such as PNG or JPEG.
    ///   - replacingExistingSource: Whether to replace the input in the connected room.
    ///
    /// - Returns: The local track continuously delivering image frames.
    ///
    /// - Throws: An error if image data is invalid, a source cannot be replaced, or preparation fails.
    func createLocalImageStream(
        imageData: Data,
        replacingExistingSource: Bool = false
    ) async throws -> RealtimeMediaStream {
        let imageController = try requiredImageController()
        return try await createSource(
            kind: .image,
            replacingExistingSource: replacingExistingSource
        ) {
            try await imageController.createLocalImageStream(
                imageData: imageData
            )
        }
    }

    /// Creates a local stream from a decoded image.
    ///
    /// - Parameters:
    ///   - decodedImage: The orientation-corrected image.
    ///   - replacingExistingSource: Whether to replace the input in the connected room.
    ///
    /// - Returns: The local track continuously delivering image frames.
    ///
    /// - Throws: An error if a source cannot be replaced or image preparation fails.
    func createLocalImageStream(
        decodedImage: any DecodedImage,
        replacingExistingSource: Bool = false
    ) async throws -> RealtimeMediaStream {
        let imageController = try requiredImageController()
        return try await createSource(
            kind: .image,
            replacingExistingSource: replacingExistingSource
        ) {
            try await imageController.createLocalImageStream(
                decodedImage: decodedImage
            )
        }
    }

    /// Creates a local stream from an image file.
    ///
    /// - Parameters:
    ///   - fileURL: The URL of a readable local image file.
    ///   - replacingExistingSource: Whether to replace the input in the connected room.
    ///
    /// - Returns: The local track continuously delivering image frames.
    ///
    /// - Throws: An error if a source cannot be replaced or the image cannot be prepared.
    func createLocalImageStream(
        fileURL: URL,
        replacingExistingSource: Bool = false
    ) async throws -> RealtimeMediaStream {
        let imageController = try requiredImageController()
        return try await createSource(
            kind: .image,
            replacingExistingSource: replacingExistingSource
        ) {
            try await imageController.createLocalImageStream(
                fileURL: fileURL
            )
        }
    }

    /// Creates a local stream from a video file.
    ///
    /// - Parameters:
    ///   - fileURL: The URL of a readable local video file.
    ///   - replacingExistingSource: Whether to replace the input in the connected room.
    ///
    /// - Returns: The local media stream looping the video file.
    ///
    /// - Throws: An error if a source cannot be replaced or playback cannot start.
    func createLocalVideoStream(
        fileURL: URL,
        replacingExistingSource: Bool = false
    ) async throws -> RealtimeMediaStream {
        let videoController = try requiredVideoController()
        return try await createSource(
            kind: .video,
            replacingExistingSource: replacingExistingSource
        ) {
            try await videoController.createLocalVideoStream(
                fileURL: fileURL
            )
        }
    }

    /// Stops the camera stream and releases its preview and RTC resources; other input sources are
    /// unaffected.
    func stopLocalCameraStream() async {
        await stopSource(ifKindIs: .camera)
    }

    /// Stops the image stream and releases frame delivery, preview, and RTC resources; other input
    /// sources are unaffected.
    func stopLocalImageStream() async {
        await stopSource(ifKindIs: .image)
    }

    /// Stops video file playback and releases preview and RTC resources; other input sources are
    /// unaffected.
    func stopLocalVideoStream() async {
        await stopSource(ifKindIs: .video)
    }

    /// Binds an external source as a local video stream.
    ///
    /// - Parameters:
    ///   - source: The video source owned by your app.
    ///   - replacingExistingSource: Whether the old input can be stopped while retaining the engine.
    ///
    /// - Returns: The local external video stream.
    ///
    /// - Throws: An error if an input cannot be replaced, a component is unavailable, or binding fails.
    func createExternalVideoStream(
        source: any RealtimeExternalVideoSource,
        replacingExistingSource: Bool
    ) async throws -> RealtimeMediaStream {
        guard let externalController else {
            throw XmaxError(
                code: .internalError,
                message: "External video media is unavailable"
            )
        }
        return try await createSource(kind: .external, replacingExistingSource: replacingExistingSource) {
            try await externalController.createExternalVideoStream(source: source)
        }
    }

    /// Unbinds external video without releasing your app's capture or playback resources.
    func stopExternalVideoStream() async {
        await stopSource(ifKindIs: .external)
    }

    /// Stops local media and releases the RTC engine.
    func stopLocalStream() async {
        guard let activeSource else {
            await releaseRetainedEngine()
            return
        }
        await stopSource(ifKindIs: activeSource.kind)
    }

    /// Releases the RTC engine retained by a failed replacement.
    func releaseRetainedEngine() async {
        guard hasRetainedEngine else { return }

        hasRetainedEngine = false
        await rtcManager.destroy()
    }

    /// Mutes or restores local preview without changing playback timing or RTC audio.
    ///
    /// - Parameter muted: `true` to mute only local playback;
    func setLocalAudioPreviewMuted(
        _ muted: Bool
    ) async {
        guard activeSource?.kind == .video, let videoController else {
            return
        }
        await videoController.setLocalAudioPreviewMuted(muted)
    }

    /// Sets the local video file preview volume.
    ///
    /// - Parameter volume: The validated volume, in the range `0...1`.
    func setLocalAudioVolume(
        _ volume: Float
    ) async {
        await videoController?.setLocalAudioVolume(volume)
    }

    /// Switches the active camera while retaining its track and preview binding.
    /// - Parameter selection: The target camera position or device ID.
    /// - Returns: The local stream with its updated camera device.
    /// - Throws: An error if no camera is active, an operation conflicts, or switching fails.
    func switchCamera(_ selection: RealtimeCamera) async throws -> RealtimeMediaStream {
        try requireCameraSource()
        try ensureNoOperationInProgress()
        return try await cameraController.switchCamera(selection)
    }

    /// Updates the active camera stream's microphone selection and verifies any live route change.
    func switchMicrophone(deviceId: String?) async throws {
        try requireCameraSource()
        try ensureNoOperationInProgress()
        try await cameraController.switchMicrophone(deviceId: deviceId)
    }

    /// Applies a rotation correction to the active camera's subsequent frames.
    func setCameraRotation(rotation: RealtimeCameraRotation) async throws {
        try requireCameraSource()
        try ensureNoOperationInProgress()
        try await cameraController.setCameraRotation(rotation: rotation)
    }

    private func requireCameraSource() throws {
        guard activeSource?.kind == .camera else {
            throw XmaxError(
                code: .invalidConfiguration,
                message: "The current local media source is not a camera"
            )
        }
    }

    /// Updates camera orientation and dimensions for the preview window.
    ///
    /// - Throws: An error if the model rejects the dimensions or capture configuration fails.
    func updateCameraOrientation() async throws {
        guard activeSource?.kind == .camera, let track = currentTrack,
            let orientation = await track.displayOrientation
        else {
            return
        }
        guard currentTrack === track else {
            return
        }
        try await cameraController.updateOrientation(orientation)
    }

    /// Updates the active camera format while retaining its track.
    ///
    /// - Parameter videoFormat: The new dimensions, frame rate, and encoding settings.
    ///
    /// - Throws: An error if no camera exists, a media operation conflicts, or configuration fails.
    func updateCameraFormat(
        videoFormat: RealtimeVideoFormat
    ) async throws {
        guard activeSource?.kind == .camera else {
            throw XmaxError(
                code: .invalidConfiguration,
                message: "Camera preview is not started"
            )
        }
        try ensureNoOperationInProgress()
        try await cameraController.updateVideoFormat(videoFormat)
    }

    /// Checks whether a stream belongs to the active media source.
    ///
    /// - Parameter stream: The stream whose ownership is checked.
    ///
    /// - Returns: `true` if the active source owns the stream's video track; otherwise `false`.
    func owns(
        _ stream: RealtimeMediaStream
    ) -> Bool {
        guard let videoTrack = stream.videoTrack else {
            return false
        }
        return videoTrack === currentTrack
    }
}

private extension MediaController {

    /// The active local input source.
    enum LocalMediaKind: Sendable {

        /// Live camera capture.
        case camera

        /// Repeated image frames.
        case image

        /// Video file playback.
        case video

        /// Video frames supplied by your app.
        case external
    }

    /// The identity and kind of an active media source.
    final class ActiveLocalMediaSource {

        /// The source identifier.
        let id: UUID

        /// The active local media source.
        let kind: LocalMediaKind

        /// Creates a media source context.
        init(
            id: UUID,
            kind: LocalMediaKind
        ) {
            self.id = id
            self.kind = kind
        }
    }

    /// A media creation task associated with its source.
    struct LocalMediaOperation {

        /// The media creation operation identifier.
        let id: UUID

        /// The media source revision for this operation.
        let sourceID: UUID

        /// The asynchronous local stream creation task.
        let task: Task<RealtimeMediaStream, any Error>
    }

    /// A media stop task associated with its source.
    struct LocalMediaStopOperation {

        /// The media stop operation identifier.
        let id: UUID

        /// The media source being stopped.
        let sourceID: UUID

        /// The resource cleanup task.
        let task: Task<Void, Never>
    }

    /// Claims media ownership and creates a local stream.
    ///
    /// - Parameters:
    ///   - kind: The source type to create.
    ///   - replacingExistingSource: Whether the old input can be stopped while retaining the engine.
    ///   - body: The creation operation performed after engine initialization.
    ///
    /// - Returns: The created local stream whose binding remains current.
    ///
    /// - Throws: An error if a source exists, initialization or creation fails, or the call is
    ///   cancelled.
    func createSource(
        kind: LocalMediaKind,
        replacingExistingSource: Bool,
        operation body:
            @escaping @Sendable () async throws ->
            RealtimeMediaStream
    ) async throws -> RealtimeMediaStream {
        guard activeSource == nil || (replacingExistingSource && mediaOperation == nil && stopOperation == nil) else {
            throw XmaxError(
                code: .invalidConfiguration,
                message: "Stop the current local media stream before creating another one"
            )
        }

        let previousKind = activeSource?.kind
        let sourceID = UUID()
        hasRetainedEngine = false
        activeSource = ActiveLocalMediaSource(
            id: sourceID,
            kind: kind
        )
        let operation = makeMediaOperation(sourceID: sourceID) {
            if let previousKind {
                await self.stopSource(kind: previousKind)
            } else if !replacingExistingSource {
                try await self.rtcManager.initialize()
            }
            try Task.checkCancellation()
            return try await body()
        }
        mediaOperation = operation

        do {
            let stream = try await withTaskCancellationHandler {
                try await operation.task.value
            } onCancel: {
                operation.task.cancel()
            }
            try ensureCreationActive(sourceID: sourceID)
            clearMediaOperation(id: operation.id)
            return stream
        } catch {
            clearMediaOperation(id: operation.id)
            if activeSource?.id == sourceID, stopOperation?.sourceID != sourceID {
                if replacingExistingSource {
                    hasRetainedEngine = true
                } else {
                    await rtcManager.destroy()
                }
                activeSource = nil
            }
            throw XmaxError.from(error)
        }
    }

    /// Stops a local source of the specified type.
    ///
    /// - Parameter kind: The source type to stop.
    func stopSource(
        ifKindIs kind: LocalMediaKind
    ) async {
        guard let activeSource, activeSource.kind == kind else {
            return
        }
        let sourceID = activeSource.id
        if let stopOperation, stopOperation.sourceID == sourceID {
            await stopOperation.task.value
            return
        }

        let operationID = UUID()
        let task = Task { [weak self] in
            guard let self else {
                return
            }
            await self.performStop(
                sourceID: sourceID,
                operationID: operationID
            )
        }

        stopOperation = LocalMediaStopOperation(
            id: operationID,
            sourceID: sourceID,
            task: task
        )
        await task.value
    }

    /// Waits for media creation and releases the source and RTC engine.
    ///
    /// - Parameters:
    ///   - sourceID: The media source to release.
    ///   - operationID: The current stop operation identifier.
    func performStop(
        sourceID: UUID,
        operationID: UUID
    ) async {
        if let mediaOperation, mediaOperation.sourceID == sourceID {
            do {
                _ = try await mediaOperation.task.value
            } catch {
                if !Self.isCancelled(error) {
                    XmaxLogger.realtime.error(
                        message: "等待本地媒体操作结束失败 "
                            + "(Failed to Await Local Media Operation Completion)\n"
                            + "└─ \(XmaxLogger.localized("原因：", "Reason: "))"
                            + (error as NSError).localizedDescription
                    )
                }
            }
        }

        if let activeSource, activeSource.id == sourceID {
            await stopSource(kind: activeSource.kind)
            await rtcManager.destroy()
            self.activeSource = nil
        }
        if stopOperation?.id == operationID {
            stopOperation = nil
        }
    }

    /// Stops a local source of the specified type.
    ///
    /// - Parameter kind: The source type to stop.
    func stopSource(
        kind: LocalMediaKind
    ) async {
        switch kind {
        case .camera:
            await cameraController.stopLocalCameraStream()
        case .image:
            await imageController?.stopLocalImageStream()
        case .video:
            await videoController?.stopLocalVideoStream()
        case .external:
            await externalController?.stopExternalVideoStream()
        }
    }

    /// Returns the track owned by a source type.
    ///
    /// - Parameter kind: The local source type.
    ///
    /// - Returns: The source's video track, or `nil` before creation.
    func currentTrack(
        for kind: LocalMediaKind
    ) -> RealtimeVideoTrack? {
        switch kind {
        case .camera:
            cameraController.currentTrack
        case .image:
            imageController?.currentTrack
        case .video:
            videoController?.currentTrack
        case .external:
            externalController?.currentTrack
        }
    }

    /// Returns the configured image controller.
    ///
    /// - Returns: The image controller.
    ///
    /// - Throws: An error if image input is not configured.
    func requiredImageController() throws -> any ImageControlling {
        guard let imageController else {
            throw XmaxError(
                code: .internalError,
                message: "Local image media is unavailable"
            )
        }
        return imageController
    }

    /// Returns the configured video file controller.
    ///
    /// - Returns: The video file controller.
    ///
    /// - Throws: An error if video file input is not configured.
    func requiredVideoController() throws -> any VideoControlling {
        guard let videoController else {
            throw XmaxError(
                code: .internalError,
                message: "Local video media is unavailable"
            )
        }
        return videoController
    }

    /// Creates an asynchronous media operation for a source.
    ///
    /// - Parameters:
    ///   - sourceID: The operation's media source identifier.
    ///   - operation: The asynchronous stream creation operation.
    ///
    /// - Returns: The identified media operation and task.
    func makeMediaOperation(
        sourceID: UUID,
        operation: @escaping @Sendable () async throws -> RealtimeMediaStream
    ) -> LocalMediaOperation {
        LocalMediaOperation(
            id: UUID(),
            sourceID: sourceID,
            task: Task(operation: operation)
        )
    }

    /// Verifies that media creation still belongs to the active source.
    ///
    /// - Parameter sourceID: The source being created.
    ///
    /// - Throws: A cancellation error if the source is stale or stopping.
    func ensureCreationActive(
        sourceID: UUID
    ) throws {
        guard activeSource?.id == sourceID, stopOperation?.sourceID != sourceID else {
            throw XmaxError(
                code: .cancelled,
                message: "Local media stream creation was cancelled"
            )
        }
    }

    /// Verifies that no media creation or stop operation is pending.
    ///
    /// - Throws: An error if a media operation is still pending.
    func ensureNoOperationInProgress() throws {
        guard mediaOperation == nil, stopOperation == nil else {
            throw XmaxError(
                code: .invalidConfiguration,
                message: "Another local media operation is already in progress"
            )
        }
    }

    /// Clears a matching media creation operation.
    ///
    /// - Parameter id: The operation identifier to clear.
    func clearMediaOperation(
        id: UUID
    ) {
        if mediaOperation?.id == id {
            mediaOperation = nil
        }
    }

    /// Checks whether an error represents SDK cancellation.
    ///
    /// - Parameter error: The error to check.
    ///
    /// - Returns: `true` if the SDK error code is cancellation.
    static func isCancelled(
        _ error: any Error
    ) -> Bool {
        (error as? XmaxError)?.code == .cancelled
    }
}
