//
//  MediaControlling.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import Foundation

/// A handler for media video frames.
typealias MediaVideoFrameListener = @Sendable (VideoFrame) throws -> Void

/// A handler for media audio frames.
typealias MediaAudioFrameListener = @Sendable (AudioFrame) throws -> Void

/// The media layer interface used by Core.
protocol MediaControlling: Actor, InteractionControlling {

    /// The active local video track.
    var currentTrack: RealtimeVideoTrack? {
        get
    }

    /// The current local video format.
    var currentVideoFormat: RealtimeVideoFormat? {
        get
    }

    /// Whether the source includes SDK-managed audio.
    var hasAudio: Bool {
        get
    }

    /// The local video file preview volume.
    var localAudioVolume: Float {
        get async
    }

    /// Sets a one-shot camera readiness handler.
    ///
    /// - Parameter handler: The handler called after a valid frame and preview binding, or `nil` to
    ///   remove it.
    func setCameraPreviewReadyHandler(
        _ handler: CameraPreviewReadyHandler?
    )

    /// Creates a camera stream and starts local preview.
    ///
    /// - Parameters:
    ///   - videoFormat: The requested camera video format.
    ///   - configuration: The camera and microphone selection and capture settings.
    ///   - replacingExistingSource: Whether to replace the input while retaining the RTC room.
    ///
    /// - Returns: The local camera media stream.
    ///
    /// - Throws: An error if camera permission, RTC initialization, or capture startup fails; an
    ///   existing active media source also prevents creation.
    func createLocalCameraStream(
        videoFormat: RealtimeVideoFormat,
        configuration: CameraInputConfiguration,
        replacingExistingSource: Bool
    ) async throws -> RealtimeMediaStream

    var cameraWarmupMs: Int64 { get async }

    /// Starts microphone capture for a configured camera source.
    ///
    /// - Throws: An error if the operation is cancelled or RTC audio capture cannot start.
    func startMicrophoneCapture() throws

    /// Waits for an explicitly selected microphone to become the active input.
    func waitForMicrophoneInput() async throws

    /// Stops microphone capture while retaining camera preview and configuration.
    ///
    /// - Throws: An error if RTC audio capture cannot stop.
    func stopMicrophoneCapture() throws

    /// Stops the camera stream and releases its preview and RTC resources; other input sources are
    /// unaffected.
    func stopLocalCameraStream() async

    /// Switches the active camera while retaining its track and preview binding.
    /// - Parameter selection: The target camera position or device ID.
    /// - Returns: The local stream with its updated camera device.
    /// - Throws: An error if no camera is active, an operation conflicts, or switching fails.
    func switchCamera(_ selection: RealtimeCamera) async throws -> RealtimeMediaStream

    /// Updates the active camera stream's microphone selection and verifies any live route change.
    func switchMicrophone(deviceId: String?) async throws

    /// Applies a rotation correction to the active camera's subsequent frames.
    func setCameraRotation(rotation: RealtimeCameraRotation) async throws

    /// Updates camera orientation and dimensions for the preview window.
    ///
    /// - Throws: An error if the model rejects the dimensions or capture configuration fails.
    func updateCameraOrientation() async throws

    /// Updates the camera format while retaining its track and preview bindings.
    ///
    /// - Parameter videoFormat: The output dimensions, capture frame rate, and encoding settings.
    ///
    /// - Throws: An error if the source is not a camera, an operation conflicts, or configuration
    ///   fails.
    func updateCameraFormat(
        videoFormat: RealtimeVideoFormat
    ) async throws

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
        replacingExistingSource: Bool
    ) async throws -> RealtimeMediaStream

    /// Creates a local stream from a decoded image.
    ///
    /// - Parameters:
    ///   - decodedImage: The orientation-corrected decoded image.
    ///   - replacingExistingSource: Whether to replace the input in the connected room.
    ///
    /// - Returns: The local track continuously delivering image frames.
    ///
    /// - Throws: An error if a source cannot be replaced or image preparation fails.
    func createLocalImageStream(
        decodedImage: any DecodedImage,
        replacingExistingSource: Bool
    ) async throws -> RealtimeMediaStream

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
        replacingExistingSource: Bool
    ) async throws -> RealtimeMediaStream

    /// Stops the image stream and releases frame delivery, preview, and RTC resources; other input
    /// sources are unaffected.
    func stopLocalImageStream() async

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
        replacingExistingSource: Bool
    ) async throws -> RealtimeMediaStream

    /// Stops video file playback and releases preview and RTC resources; other input sources are
    /// unaffected.
    func stopLocalVideoStream() async

    /// Binds an external video source for preview.
    ///
    /// - Parameters:
    ///   - source: The video source owned by your app.
    ///   - replacingExistingSource: Whether the old input can be stopped while retaining the engine.
    ///
    /// - Returns: The local media stream for preview and generation.
    ///
    /// - Throws: An error if an input cannot be replaced, the format is invalid, or binding fails.
    func createExternalVideoStream(
        source: any RealtimeExternalVideoSource,
        replacingExistingSource: Bool
    ) async throws -> RealtimeMediaStream

    /// Unbinds external video and preview without releasing your app's capture resources.
    func stopExternalVideoStream() async

    /// Stops local media and releases the RTC engine.
    func stopLocalStream() async

    /// Releases the RTC engine retained by a failed input replacement.
    func releaseRetainedEngine() async

    /// Mutes or restores local preview without changing playback timing or RTC audio.
    ///
    /// - Parameter muted: `true` to mute only local playback; `false` restores its configured
    ///   volume.
    func setLocalAudioPreviewMuted(
        _ muted: Bool
    ) async

    /// Sets the local video file preview volume.
    ///
    /// - Parameter volume: The validated volume, in the range `0...1`.
    func setLocalAudioVolume(
        _ volume: Float
    ) async

    /// Checks whether a stream belongs to the active media source.
    ///
    /// - Parameter stream: The stream whose ownership is checked.
    ///
    /// - Returns: `true` if the active source owns the stream's video track; otherwise `false`.
    func owns(
        _ stream: RealtimeMediaStream
    ) -> Bool
}
