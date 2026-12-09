//
//  TrtcRtcPlatform.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

#if TRTC
import AVFAudio
import CoreVideo
import Foundation
@preconcurrency import TXLiteAVSDK_TRTC
@_spi(RTCAdapter) import XmaxSDK

/// Adapts the TRTC engine to XmaxSDK's media and room interfaces.
final class TrtcRtcPlatform: RtcPlatform, @unchecked Sendable {

    /// Serializes native lifecycle operations and callback registration.
    let lock = NSRecursiveLock()

    /// The TRTC singleton owned by this engine lease.
    let cloud: TRTCCloud

    /// TRTC confirms a new subscription on its first usable decoded frame.
    let requiresMatchingTaskIDForFirstFrame = false

    /// The room holding the native connection until its exit callback.
    private var activeRoom: TrtcRtcRoom?

    /// A quick reconnect waiting for the native room to finish exiting.
    private var pendingRoom: (room: TrtcRtcRoom, params: TRTCParams)?

    /// The current audio source.
    private var audioSource: AudioSource?

    /// Whether the native source is running since the last room exit.
    private var audioRunning = false

    /// Whether the app's audio session must be reactivated after leaving.
    private var preservesAudioSession = false

    /// Converts Xmax's monotonic media timeline to the TRTC capture clock.
    private let ptsOffset = Int64(clamping: TRTCCloud.generateCustomPTS())
        - Int64(ProcessInfo.processInfo.systemUptime * 1_000)

    /// The audio input currently enabled in the engine.
    private enum AudioSource {
        case microphone
        case external
    }

    /// Adapts the cloud instance acquired for this engine lease.
    init(
        cloud: TRTCCloud
    ) {
        self.cloud = cloud
    }

    /// Preserves audio session activity for an external capture source.
    func preserveAudioSessionOnDisconnect() {
        lock.withLock { preservesAudioSession = true }
    }

    /// Applies the closest native preset in the input orientation.
    func configureVideoEncoding(
        _ configuration: VideoEncodingConfiguration
    ) throws {
        let width = max(configuration.width, configuration.height)
        let height = min(configuration.width, configuration.height)
        guard width > 0, height > 0 else {
            throw XmaxError(code: .invalidConfiguration, message: "Invalid TRTC video dimensions")
        }
        let aspect = Double(width) / Double(height)
        let preset = Self.resolutions.min { lhs, rhs in
            let left = abs(Double(lhs.width) / Double(lhs.height) - aspect)
            let right = abs(Double(rhs.width) / Double(rhs.height) - aspect)
            if left != right { return left < right }
            return abs(lhs.width - width) + abs(lhs.height - height)
                < abs(rhs.width - width) + abs(rhs.height - height)
        }
        guard let preset, let resolution = TRTCVideoResolution(rawValue: preset.value) else {
            throw XmaxError(code: .rtcError, message: "TRTC encoder resolution is unavailable")
        }
        let encoder = TRTCVideoEncParam()
        encoder.videoResolution = resolution
        encoder.resMode = configuration.width < configuration.height ? .portrait : .landscape
        encoder.videoFps = Int32(clamping: configuration.frameRate)
        encoder.videoBitrate = Int32(clamping: max(0, configuration.maximumBitrate))
        encoder.minVideoBitrate = Int32(clamping: max(0, configuration.minimumBitrate))
        encoder.enableAdjustRes = false
        let qos = TRTCNetworkQosParam()
        qos.preference = configuration.encoderPreference == .maintainQuality ? .clear : .smooth
        lock.withLock {
            cloud.setVideoEncoderParam(encoder)
            cloud.setNetworkQosParam(qos)
        }
    }

    /// Enables the SDK's externally captured video frames.
    func useExternalVideoSource() {
        lock.withLock { cloud.enableCustomVideoCapture(.big, enable: true) }
    }

    /// Enables native microphone capture until the next unpublish or disconnect.
    func startAudioCapture() {
        startAudio(.microphone)
    }

    /// Stops native microphone capture.
    func stopAudioCapture() {
        stopAudio(.microphone)
    }

    /// Enables external PCM capture.
    func startExternalAudioSource() {
        startAudio(.external)
    }

    /// Stops external PCM capture.
    func stopExternalAudioSource() {
        stopAudio(.external)
    }

    /// Submits a frame on the native capture timeline.
    func pushExternalVideoFrame(
        _ frame: VideoFrame,
        generationMetadata: GenerationFrameMetadata
    ) throws -> Bool {
        let pixels = try frame.makePixelBuffer()
        let nativeFrame = TRTCVideoFrame()
        nativeFrame.pixelFormat = CVPixelBufferGetPlaneCount(pixels) == 2 ? ._NV12 : ._32BGRA
        nativeFrame.bufferType = .pixelBuffer
        nativeFrame.pixelBuffer = pixels
        nativeFrame.width = UInt32(CVPixelBufferGetWidth(pixels))
        nativeFrame.height = UInt32(CVPixelBufferGetHeight(pixels))
        nativeFrame.rotation = TRTCVideoRotation(rawValue: frame.rotationDegrees / 90) ?? ._0
        nativeFrame.timestamp = timestamp(for: frame.timestampUs)
        lock.withLock { cloud.sendCustomVideoData(.big, frame: nativeFrame) }
        return true
    }

    /// Submits an owned PCM packet on the same timeline as video.
    func pushExternalAudioFrame(
        _ frame: AudioFrame
    ) throws {
        guard let sampleRate = TRTCAudioSampleRate(rawValue: AudioFrame.sampleRate) else {
            throw XmaxError(code: .rtcError, message: "TRTC does not recognize the external audio sample rate")
        }
        let nativeFrame = TRTCAudioFrame()
        nativeFrame.data = frame.data
        nativeFrame.sampleRate = sampleRate
        nativeFrame.channels = Int32(AudioFrame.channelCount)
        nativeFrame.timestamp = timestamp(for: frame.timestampUs)
        lock.withLock {
            guard audioSource == .external else { return }
            cloud.sendCustomAudioData(nativeFrame)
        }
    }

    /// Creates an unjoined room for this engine.
    func createRoom(
        roomID: String
    ) -> any RtcRoom {
        TrtcRtcRoom(platform: self, roomID: roomID)
    }

    /// Enters immediately or waits for the prior native exit callback.
    func enter(
        _ room: TrtcRtcRoom,
        params: TRTCParams
    ) {
        lock.withLock {
            guard activeRoom == nil else {
                pendingRoom = (room, params)
                return
            }
            activeRoom = room
            room.enterNative(params: params)
        }
    }

    /// Requests native exit or removes a room whose join is still queued.
    func leave(
        _ room: TrtcRtcRoom
    ) {
        lock.withLock {
            if activeRoom === room {
                cloud.exitRoom()
            } else if pendingRoom?.room === room {
                pendingRoom = nil
            }
        }
    }

    /// Releases the native room and starts any queued reconnect.
    func didLeave(
        _ room: TrtcRtcRoom
    ) {
        lock.withLock {
            guard activeRoom === room else { return }
            cloud.removeDelegate(room)
            activeRoom = nil
            audioRunning = false
            if preservesAudioSession {
                try? AVAudioSession.sharedInstance().setActive(true)
            }
            if let pendingRoom {
                self.pendingRoom = nil
                enter(pendingRoom.room, params: pendingRoom.params)
            }
        }
    }

    /// Restarts retained capture settings after a room exit and keeps publication muted.
    func prepareAudioForJoin() {
        lock.withLock {
            cloud.muteLocalAudio(true)
            if let audioSource, !audioRunning { startAudio(audioSource) }
        }
    }

    /// Applies native capture mode before publication is enabled by the room.
    private func startAudio(
        _ source: AudioSource
    ) {
        lock.withLock {
            guard audioSource != source || !audioRunning else { return }
            if audioRunning { cloud.stopLocalAudio() }
            cloud.enableCustomAudioCapture(source == .external)
            cloud.muteLocalAudio(true)
            cloud.startLocalAudio(.default)
            audioSource = source
            audioRunning = true
        }
    }

    /// Stops capture only when the requested source owns it.
    private func stopAudio(
        _ source: AudioSource
    ) {
        lock.withLock {
            guard audioSource == source else { return }
            if audioRunning { cloud.stopLocalAudio() }
            if source == .external { cloud.enableCustomAudioCapture(false) }
            audioSource = nil
            audioRunning = false
        }
    }

    /// Maps the source timestamp to the TRTC clock in milliseconds.
    private func timestamp(
        for timestampUs: Int64
    ) -> UInt64 {
        UInt64(clamping: timestampUs / 1_000 + ptsOffset)
    }

    /// Native landscape presets, also available in portrait orientation.
    private static let resolutions: [(width: Int, height: Int, value: Int)] = [
        (120, 120, 1), (160, 160, 3), (270, 270, 5), (480, 480, 7),
        (160, 120, 50), (240, 180, 52), (280, 210, 54), (320, 240, 56),
        (400, 300, 58), (480, 360, 60), (640, 480, 62), (960, 720, 64),
        (160, 90, 100), (256, 144, 102), (320, 180, 104), (480, 270, 106),
        (640, 360, 108), (960, 540, 110), (1280, 720, 112), (1920, 1080, 114)
    ]
}
#endif
