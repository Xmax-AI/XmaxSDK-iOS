//
//  XmaxRealtimeManaging.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// An interface for local media, realtime connections, and video generation.
public protocol XmaxRealtimeManaging: Sendable {

    /// The realtime configuration.
    var options: RealtimeConfiguration {
        get
    }

    /// The current connection and generation state.
    var currentState: RealtimeState {
        get async
    }

    /// Sets the realtime state listener.
    ///
    /// - Parameter listener: The state change handler, or `nil` to remove the listener.
    func setStateListener(
        _ listener: RealtimeStateListener?
    ) async

    /// The camera's resolved media format, or `nil` without a camera stream. Uplink quality changes
    /// do not affect it.
    var currentCameraFormat: RealtimeVideoFormat? {
        get async
    }

    /// Updates a ready, disconnected camera stream while preserving its track and view bindings.
    ///
    /// A changed format takes effect when capture produces its first frame. If startup fails,
    /// the SDK attempts to restore the previous format before returning the error.
    ///
    /// - Parameter videoFormat: The new capture dimensions, frame rate, and encoding settings.
    ///   Dimensions must match a supported model format and the frame rate must be in `1...30` fps.
    ///
    /// - Throws: An error if the state or format is invalid, another operation is active, or device
    ///   configuration fails.
    func updateCameraFormat(
        videoFormat: RealtimeVideoFormat
    ) async throws

    /// Updates a ready, disconnected camera's framing ratio while preserving the track, frame rate,
    /// and encoding settings.
    ///
    /// A changed ratio takes effect when capture produces its first frame. If startup fails,
    /// the SDK attempts to restore the previous format before returning the error.
    ///
    /// - Parameter videoFormat: The framing ratio used to select the model's output dimensions.
    ///
    /// - Throws: An error if the state or ratio is invalid, another operation is active, or device
    ///   configuration fails.
    func updateCameraFormat(
        videoFormat: RealtimeCameraRatio
    ) async throws

    /// Applies a clockwise correction to the active camera's preview and generation input.
    ///
    /// Subsequent frames use the corrected angle within the configured output dimensions.
    /// The video track, preview binding, RTC connection, and generation task are retained.
    ///
    /// - Parameter rotation: The correction from automatic orientation. Use `.rotation0` to
    ///   restore automatic orientation.
    ///
    /// - Throws: An error if no camera is active or another operation prevents the update.
    func setCameraRotation(
        rotation: RealtimeCameraRotation
    ) async throws

    /// The applied uplink level, or `nil` before connection completes or after disconnection
    /// begins.
    var uplinkQualityLevel: RealtimeQualityLevel? {
        get async
    }

    /// Changes the uplink encoding level during generation without changing capture or generation
    /// dimensions.
    ///
    /// Automatic adaptation may subsequently change the level; a manual selection does not lock it.
    ///
    /// - Parameter level: The requested uplink quality level.
    ///
    /// - Throws: An error if generation is inactive, an operation conflicts or is cancelled, or
    ///   encoder configuration fails.
    func setUplinkQualityLevel(
        _ level: RealtimeQualityLevel
    ) async throws

    /// The submitted downlink level, or `nil` before connection completes or after disconnection
    /// begins.
    ///
    /// The server may begin returning the new dimensions after this value changes.
    var downlinkQualityLevel: RealtimeQualityLevel? {
        get async
    }

    /// Changes the downlink level during generation while retaining frame interpolation limits.
    ///
    /// Automatic adaptation may subsequently change the level; a manual selection does not lock it.
    ///
    /// - Parameter level: The requested downlink quality level.
    ///
    /// - Throws: An error if generation is inactive, an operation conflicts or is cancelled, or
    ///   signaling or rendering configuration fails.
    func setDownlinkQualityLevel(
        _ level: RealtimeQualityLevel
    ) async throws

    /// Whether remote video frame interpolation is currently enabled.
    var isFrameInterpolationEnabled: Bool {
        get async
    }

    /// Enables or disables frame interpolation for remote video.
    ///
    /// This setting overrides the initial configuration. Enabling interpolation requests reduced
    /// output dimensions; disabling it restores the dimensions for the current quality level
    /// without reconnecting or restarting generation. Original frames remain visible while output
    /// dimensions change.
    ///
    /// - Parameter enabled: Whether to enable remote video frame interpolation.
    ///
    /// - Throws: An error if another operation is active, interpolation is unsupported, or
    ///   signaling fails.
    func setFrameInterpolationEnabled(
        _ enabled: Bool
    ) async throws

    /// The local media preview volume, in the range `0...1`.
    var localAudioVolume: Float {
        get async
    }

    /// Sets the local media preview volume.
    ///
    /// - Parameter volume: The preview volume, in the range `0...1`.
    ///
    /// - Throws: An error if the volume is outside the valid range.
    func setLocalAudioVolume(
        _ volume: Float
    ) async throws

    /// The remote audio playback volume, in the range `0...1`.
    ///
    /// Creating a video file stream sets this value to 1. Other local stream types set it to 0.
    var remoteAudioVolume: Float {
        get async
    }

    /// Sets the remote audio playback volume.
    ///
    /// The setting is retained before connection or subscription and applied before remote audio
    /// playback. Call this method after creating the local stream to override its initial volume.
    ///
    /// - Parameter volume: The remote playback volume, in the range `0...1`.
    ///
    /// - Throws: An error if the volume is invalid or RTC volume configuration fails.
    func setRemoteAudioVolume(
        _ volume: Float
    ) async throws

    /// Registers a listener for decoded RTC room events. Pass `nil` to remove it.
    ///
    /// Register before connecting to observe messages as soon as the room opens. The listener
    /// stays registered across room changes. Callbacks run serially on the signaling actor and
    /// should return promptly.
    func setRoomMessageListener(
        _ listener: RealtimeRoomMessageListener?
    ) async

    /// Delivers video frames accepted by the Agora uplink, with the input task and frame IDs.
    ///
    /// Callbacks run serially on a background queue. The SDK owns the copied pixels, which can be
    /// retained after the callback returns. Match events from this listener with remote video using
    /// both IDs. Passing `nil` invalidates queued callbacks.
    func setLocalMediaFrameListener(
        _ listener: RealtimeMediaFrameListener?
    ) async

    /// Sets one listener for the result user's PCM and processed remote video.
    ///
    /// Audio is copied before remote-user mixing; video includes optional interpolation. Both use
    /// the receiver rendering timeline. Audio time advances by sample count between explicit
    /// discontinuities. Registration does not change playback volume or audio subscriptions.
    ///
    /// Call before generation or replace the listener while connected. Callbacks run on a dedicated
    /// serial background queue, in delivery order rather than cross-track PTS order. Forward packets
    /// promptly: pending output is bounded to 256 packets and 32 MiB, and discarded packets mark the
    /// next event of that track as discontinuous. A callback already running may finish after removal.
    ///
    /// - Parameter listener: The remote output handler, or `nil` to remove it and queued output.
    ///
    /// - Throws: An error if observation of an already-bound remote user cannot be configured.
    func setRemoteMediaFrameListener(
        _ listener: RealtimeMediaFrameListener?
    ) async throws

    /// Sets the uplink video statistics listener.
    ///
    /// - Parameter listener: A main-actor handler that receives `nil` when unpublished or
    ///   disconnected. Pass `nil` to remove it.
    func setUplinkVideoStatisticsListener(
        _ listener: UplinkVideoStatisticsListener?
    ) async

    /// Sets the downlink video statistics listener.
    ///
    /// - Parameter listener: A main-actor handler that receives `nil` when the result stream is
    ///   cleared. Pass `nil` to remove it.
    func setDownlinkVideoStatisticsListener(
        _ listener: DownlinkVideoStatisticsListener?
    ) async

    /// Sets the network quality listener.
    ///
    /// - Parameter listener: The uplink and downlink quality handler, or `nil` to remove it.
    func setNetworkQualityListener(
        _ listener: RealtimeNetworkQualityListener?
    ) async

    /// Sets the device performance alarm listener.
    ///
    /// - Parameter listener: The device performance alarm handler, or `nil` to remove it.
    func setPerformanceAlarmListener(
        _ listener: RealtimePerformanceAlarmListener?
    ) async

    /// Creates a local camera stream and waits for its first captured frame.
    ///
    /// Request camera and any required microphone permissions before calling. Attach the returned
    /// track to a preview view to reach `ready`. A connected room without a generation task can
    /// replace its local input and publish it through `startGeneration(localStream:)`.
    ///
    /// - Parameters:
    ///   - videoFormat: The model-supported format with a frame rate in `1...30` fps.
    ///   - camera: A position or device ID. `nil` prefers the front camera and falls back to another compatible device.
    ///   - microphone: The audio input to use when connected. Defaults to `disabled`.
    ///   - rotation: The clockwise correction from automatic orientation. Defaults to `rotation0`.
    ///   - mirror: The horizontal mirror override. `nil` mirrors front-facing cameras.
    ///   - warmupMs: Nonnegative publication warmup in milliseconds, starting at connection setup. Defaults to zero.
    ///
    /// - Returns: A local media stream containing the selected camera's video track.
    ///
    /// - Throws: An error if the options, permissions, device selection, or capture is invalid.
    func createLocalCameraStream(
        videoFormat: RealtimeVideoFormat,
        camera: RealtimeCamera?,
        microphone: RealtimeMicrophone,
        rotation: RealtimeCameraRotation,
        mirror: Bool?,
        warmupMs: Int64
    ) async throws -> RealtimeMediaStream

    /// Stops the local camera stream and updates media readiness.
    ///
    /// - Throws: An error if realtime is still connected, another operation conflicts, or the
    ///   operation is cancelled.
    func stopLocalCameraStream() async throws

    /// Toggles between built-in front and rear cameras.
    ///
    /// During generation, XmaxSDK stops the current task, switches cameras, and resumes with cached
    /// conditions in the same RTC room. The SDK waits for the new camera's first frame and tries to
    /// restore the previous camera if startup fails.
    ///
    /// - Returns: The local stream with its existing video track and updated camera device.
    ///
    /// - Throws: An error if the active camera is external or unavailable, realtime is transitioning,
    ///   or camera switching or generation restart fails.
    func toggleCamera() async throws -> RealtimeMediaStream

    /// Switches to a specific camera while preserving the track, output format, and preview binding.
    ///
    /// Call when the camera preview is ready or while connected without an active generation task.
    /// Selecting the current device returns its stream. A different device must produce its first
    /// frame before the switch completes. The SDK tries to restore the previous camera if startup fails.
    ///
    /// - Parameter deviceId: A camera identifier returned by `MediaDevices.listCameraDevices()`.
    ///
    /// - Returns: The local stream with its existing video track and updated camera device.
    ///
    /// - Throws: An error if the state or target device prevents switching.
    func switchCamera(
        deviceId: String
    ) async throws -> RealtimeMediaStream

    /// Switches the input for a camera stream created with microphone capture enabled.
    ///
    /// Call when the camera preview is ready or while connected without an active generation task.
    /// The SDK saves the selection until capture starts. During capture, the SDK verifies the new
    /// input before returning and tries to restore the previous input if switching fails.
    ///
    /// - Parameter deviceId: An ID from `MediaDevices.listMicrophoneDevices()`, or `nil` for
    ///   system-default routing.
    ///
    /// - Throws: An error if the state, stream, input selection, or audio routing prevents switching.
    func switchMicrophone(
        deviceId: String?
    ) async throws

    /// Creates a continuous video frame stream from encoded image data.
    ///
    /// The stream retains the media aspect ratio; the model selects the generation canvas
    /// separately.
    ///
    /// - Parameter imageData: Encoded image data in a supported format, such as JPEG or PNG.
    ///
    /// - Returns: A media stream containing the local image video track.
    ///
    /// - Throws: An error if configuration is invalid, an operation conflicts, or image processing
    ///   fails.
    func createLocalImageStream(
        imageData: Data
    ) async throws -> RealtimeMediaStream

    #if canImport(UIKit)

    /// Creates a continuous video frame stream from a UIKit image.
    ///
    /// The stream retains the media aspect ratio; the model selects the generation canvas
    /// separately.
    ///
    /// - Parameter image: The UIKit image to use as local input.
    ///
    /// - Returns: A media stream containing the local image video track.
    ///
    /// - Throws: An error if configuration is invalid, an operation conflicts, or image processing
    ///   fails.
    func createLocalImageStream(
        image: UIImage
    ) async throws -> RealtimeMediaStream
    #endif

    /// Creates a continuous video frame stream from a local image file.
    ///
    /// The stream retains the media aspect ratio; the model selects the generation canvas
    /// separately.
    ///
    /// - Parameter fileURL: The local image file URL.
    ///
    /// - Returns: A media stream containing the local image video track.
    ///
    /// - Throws: An error if configuration is invalid, an operation conflicts, or image processing
    ///   fails.
    func createLocalImageStream(
        fileURL: URL
    ) async throws -> RealtimeMediaStream

    /// Stops the local image stream and updates media readiness.
    ///
    /// - Throws: An error if realtime is still connected, another operation conflicts, or the
    ///   operation is cancelled.
    func stopLocalImageStream() async throws

    /// Creates a looping audio and video stream from a local video file.
    ///
    /// The stream retains the video's display aspect ratio and uses the model's default frame rate.
    /// The generation canvas is resolved separately.
    ///
    /// - Parameter fileURL: The local video file URL.
    ///
    /// - Returns: A media stream containing the local file video track.
    ///
    /// - Throws: An error if configuration is invalid, an operation conflicts, or video processing
    ///   fails.
    func createLocalVideoStream(
        fileURL: URL
    ) async throws -> RealtimeMediaStream

    /// Stops the local file video stream and updates media readiness.
    ///
    /// - Throws: An error if realtime is still connected, another operation conflicts, or the
    ///   operation is cancelled.
    func stopLocalVideoStream() async throws

    /// Binds an external video source with optional audio for realtime generation.
    ///
    /// The source frame rate must be in `1...30` fps. The frame rate and encoding settings are retained.
    /// Media dimensions are limited by the model's maximum area and aligned to multiples of 4.
    /// Submit frames at `source.videoFormat` dimensions. XmaxSDK resizes them automatically and
    /// exposes the resolved format through `sink.videoFormat`.
    ///
    /// Sources declaring `hasAudio` can submit PCM for RTC upload. XmaxSDK doesn't request
    /// microphone permission or play submitted audio locally.
    ///
    /// The state becomes `ready` when binding completes, without waiting for a frame. Disconnection
    /// preserves frame delivery and preview. `stopExternalVideoStream()` and `close()` unbind the
    /// source without taking ownership of its capture resources.
    ///
    /// - Parameter source: The video source implemented and owned by your app.
    ///
    /// - Returns: A local stream for an `XmaxRealtimeVideoView` or realtime generation.
    ///
    /// - Throws: An error if the format is invalid, a stream already exists, an operation
    ///   conflicts, or source binding fails.
    func createExternalVideoStream(
        source: any RealtimeExternalVideoSource
    ) async throws -> RealtimeMediaStream

    /// Stops external frame delivery and clears the SDK preview without taking ownership of capture
    /// resources.
    ///
    /// - Throws: An error if realtime is still connected, another operation conflicts, or the
    ///   operation is cancelled.
    func stopExternalVideoStream() async throws

    /// Establishes a realtime connection using a local stream created by this manager.
    ///
    /// - Parameter localStream: The active local media stream owned by this manager.
    ///
    /// - Returns: The connection's remote stream, which can be bound to a result view.
    ///
    /// - Throws: An error if the local stream is invalid, a connection exists, an operation
    ///   conflicts or is cancelled, or connection setup fails.
    func connect(
        localStream: RealtimeMediaStream
    ) async throws -> RealtimeMediaStream

    /// Disconnects realtime while preserving the local media preview.
    func disconnect() async

    /// Disconnects for the specified reason while preserving available local media.
    ///
    /// - Parameter reason: The reason for disconnection, such as an orientation change.
    func disconnect(
        reason: RealtimeReason
    ) async

    /// Closes the realtime lifecycle and releases the connection, local media, and RTC engine.
    ///
    /// Concurrent calls await the same cleanup task. Local streams can be created again after
    /// closing completes.
    func close() async

    /// Stops generation, unpublishes local audio and video, and stops microphone capture.
    ///
    /// Equivalent to `stopGeneration(unpublishStream: true)`.
    ///
    /// - Returns: The last task stopped in the retained room, or `nil` if no such task exists.
    ///
    /// - Throws: An error if generation or publication cleanup fails.
    @discardableResult
    func stopGeneration() async throws -> String?

    /// Stops the current generation while preserving the RTC room and local preview.
    ///
    /// This call waits for local cleanup and transmission of the stop signal. If the previous
    /// task had a result stream, the next start waits for the service to confirm it has stopped.
    ///
    /// A pending generation is cancelled. If it was still joining, the incomplete connection is
    /// cancelled. A call without a connection or pending generation has no effect.
    ///
    /// - Parameter unpublishStream: Stops local audio and video publication and microphone capture
    ///   when `true`. Pass the local stream to `startGeneration` to publish it again in the same room.
    ///   When `false`, the current publication and microphone are retained.
    ///
    /// - Returns: The last task stopped in the retained room, or `nil` if no such task exists.
    ///
    /// - Throws: An error if generation or publication cleanup fails.
    @discardableResult
    func stopGeneration(
        unpublishStream: Bool
    ) async throws -> String?

    /// Starts generation or updates the active task.
    ///
    /// Requires an open RTC connection and a published local stream.
    ///
    /// See `startGeneration(localStream:context:faceRestoration:)` for automatic connection and
    /// publication, as well as the shared completion, timeout, and cancellation rules.
    ///
    /// - Parameters:
    ///   - context: The generation conditions, or `nil` to reuse the last successful conditions on
    ///     this connection. Supply conditions for the first request.
    ///   - faceRestoration: Whether to restore the original face for this request.
    ///
    /// - Throws: An error if the connection, publication, or conditions are invalid, another
    ///   operation conflicts, or the request fails or is cancelled.
    func startGeneration(
        context: RealtimeContext?,
        faceRestoration: Bool
    ) async throws

    /// Starts generation with a local stream or updates the active task.
    ///
    /// Opens or reuses an RTC connection and publishes the local stream as needed.
    /// Local video file playback continues during connection and generation.
    ///
    /// This call waits for the first result frame when starting a task. When updating a task, it
    /// returns after sending the conditions. The 30-second deadline starts at the call and includes
    /// time spent waiting for earlier cleanup, connecting, and publishing local media.
    ///
    /// A new generation request cancels an unfinished one and waits for its cleanup.
    /// Disconnecting or closing cancels pending generation requests.
    ///
    /// - Parameters:
    ///   - localStream: The active local stream created by this manager.
    ///   - context: The generation conditions, or `nil` to reuse the last successful conditions on
    ///     this connection. Supply conditions for the first request.
    ///   - faceRestoration: Whether to restore the original face for this request.
    ///
    /// - Returns: The current connection's remote stream. Bind its `videoTrack` to a realtime
    ///   video view to display results.
    ///
    /// - Throws: An error if the local stream or conditions are invalid, another operation conflicts,
    ///   the request is cancelled or times out, or connection, publication, or generation fails.
    func startGeneration(
        localStream: RealtimeMediaStream,
        context: RealtimeContext?,
        faceRestoration: Bool
    ) async throws -> RealtimeMediaStream
}
