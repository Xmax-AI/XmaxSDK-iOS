//
//  VeRtcPlatform.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import AVFAudio
import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import VolcEngineRTC
@_spi(RTCAdapter) import XmaxSDK

/// Adapts Volcengine's engine to the SDK's media and room operations.
final class VeRtcPlatform: RtcPlatform, @unchecked Sendable {

    /// The Xmax VeRTC application used before a session is created.
    static let appID = "69a177e226e9b90176a86b96"

    /// Serializes native operations with room destruction.
    let lock = NSLock()

    /// The engine owned by this lease.
    let engine: ByteRTCEngine

    /// VeRTC requires a matching SEI task ID to confirm the first result frame.
    let requiresMatchingTaskIDForFirstFrame = true

    /// The room currently using the engine.
    private var activeRoom: VeRtcRoom?

    /// Whether the engine accepts external audio packets.
    private var externalAudioEnabled = false

    /// Paces the current publication's external PCM independently of capture callbacks.
    private lazy var audioPacer = VeRtcAudioPacer(
        engineLock: lock,
        send: { [weak self] packet in self?.sendExternalAudioPacket(packet) }
    )

    /// Whether leaving should reactivate the shared audio session.
    private var preservesAudioSession = false

    /// Retains the leased native engine.
    private init(
        engine: ByteRTCEngine
    ) {
        self.engine = engine
    }

    /// Creates the engine before the app starts local preview.
    static func create() -> (any RtcPlatform)? {
        let configuration = ByteRTCEngineConfig()
        configuration.appID = appID
        guard let engine = ByteRTCEngine.createRTCEngine(
            configuration,
            delegate: nil
        ) else { return nil }

        guard engine.setDefaultAudioRoute(.speakerphone) >= 0 else {
            destroyEngine()
            return nil
        }
        return VeRtcPlatform(engine: engine)
    }

    /// Releases the singleton after the room has been destroyed.
    static func destroyEngine() {
        ByteRTCEngine.destroyRTCEngine()
    }

    /// Keeps shared audio active for an external capture source across disconnects.
    func preserveAudioSessionOnDisconnect() {
        lock.withLock { preservesAudioSession = true }
    }

    /// Applies the requested dimensions, frame rate, and bitrate bounds.
    func configureVideoEncoding(
        _ configuration: VideoEncodingConfiguration
    ) throws {
        let encoder = ByteRTCVideoEncoderConfig()
        encoder.width = configuration.width
        encoder.height = configuration.height
        encoder.frameRate = configuration.frameRate
        encoder.maxBitrate = configuration.maximumBitrate
        encoder.minBitrate = configuration.minimumBitrate
        encoder.encoderPreference = switch configuration.encoderPreference {
        case .auto: .auto
        case .maintainFramerate: .maintainFramerate
        case .maintainQuality: .maintainQuality
        }
        try lock.withLock {
            try requireVeRtcSuccess(engine.setVideoEncoderConfig(encoder), "setVideoEncoderConfig")
        }
    }

    /// Selects the SDK's local video frames as the RTC input.
    func useExternalVideoSource() throws {
        try lock.withLock {
            try requireVeRtcSuccess(engine.setVideoSourceType(.external), "setVideoSourceType")
        }
    }

    /// Starts native microphone capture.
    func startAudioCapture() throws {
        try lock.withLock {
            stopExternalAudioPublication()
            try requireVeRtcSuccess(engine.setAudioSourceType(.internal), "setAudioSourceType")
            externalAudioEnabled = false
            try requireVeRtcSuccess(engine.startAudioCapture(), "startAudioCapture")
        }
    }

    /// Stops native microphone capture.
    func stopAudioCapture() throws {
        try lock.withLock {
            try requireVeRtcSuccess(engine.stopAudioCapture(), "stopAudioCapture")
        }
    }

    /// Selects external PCM input for the next publication.
    func startExternalAudioSource() throws {
        try lock.withLock {
            try requireVeRtcSuccess(engine.setAudioSourceType(.external), "setAudioSourceType")
            externalAudioEnabled = true
        }
    }

    /// Releases external PCM input without starting the microphone.
    func stopExternalAudioSource() throws {
        try lock.withLock {
            stopExternalAudioPublication()
            guard externalAudioEnabled else { return }
            try requireVeRtcSuccess(engine.setAudioSourceType(.internal), "setAudioSourceType")
            externalAudioEnabled = false
        }
    }

    /// Enables paced external audio after publication while the caller holds the engine lock.
    func startExternalAudioPublication() {
        if externalAudioEnabled { audioPacer.start() }
    }

    /// Flushes external audio before unpublishing while the caller holds the engine lock.
    func stopExternalAudioPublication() {
        audioPacer.stop()
    }

    /// Submits the frame with its generation identity in SEI.
    ///
    /// - Parameters:
    ///   - frame: The SDK video frame.
    ///   - generationMetadata: The task and input-frame identity.
    /// - Returns: Whether VeRTC accepted the frame.
    /// - Throws: An error if the frame cannot be converted.
    func pushExternalVideoFrame(
        _ frame: VideoFrame,
        generationMetadata: GenerationFrameMetadata
    ) throws -> Bool {
        let pixels = try frame.makePixelBuffer()
        let input = ByteRTCVideoFrameData()
        input.bufferType = .cvPixelBuffer
        input.pixelFormat = CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA
            ? .BGRA : .NV12
        input.cvpixelbuffer = pixels
        input.width = Int32(CVPixelBufferGetWidth(pixels))
        input.height = Int32(CVPixelBufferGetHeight(pixels))
        input.rotation = ByteRTCVideoRotation(rawValue: frame.rotationDegrees) ?? .rotation0
        input.timestamp = CMTime(
            value: frame.timestampUs,
            timescale: 1_000_000
        )
        input.seiData = generationMetadata.encode()
        let result = lock.withLock {
            withExtendedLifetime(pixels) {
                engine.pushExternalVideoFrame(input)
            }
        }
        return result >= 0
    }

    /// Accepts a PCM packet for timed delivery after publication.
    func pushExternalAudioFrame(
        _ frame: AudioFrame
    ) throws {
        lock.withLock { audioPacer.enqueue(frame.data) }
    }

    /// Submits one packet while the pacing callback holds the engine lock.
    private func sendExternalAudioPacket(
        _ packet: Data
    ) {
        let input = ByteRTCAudioFrame()
        input.buffer = packet
        input.samples = Int32(VeRtcAudioPacer.samplesPerPacket)
        input.channel = .mono
        input.sampleRate = .rate48000
        let result = engine.pushExternalAudioFrame(input)
        guard result != ByteRTCReturnStatus.wrongState.rawValue else { return }
        do {
            try requireVeRtcSuccess(result, "pushExternalAudioFrame")
        } catch {
            stopExternalAudioPublication()
            activeRoom?.reportExternalAudioFailure(XmaxError.from(error))
        }
    }

    /// Creates the room owned by this engine lease.
    func createRoom(
        roomID: String
    ) throws -> any RtcRoom {
        try lock.withLock {
            guard activeRoom == nil, let nativeRoom = engine.createRTCRoom(roomID) else {
                throw XmaxError(code: .rtcError, message: "Failed to create VeRTC room")
            }
            let room = VeRtcRoom(
                platform: self,
                nativeRoom: nativeRoom,
                roomID: roomID
            )
            activeRoom = room
            return room
        }
    }

    /// Releases a destroyed room while the caller holds the engine lock.
    func didDestroyRoom() {
        activeRoom = nil
        if preservesAudioSession {
            try? AVAudioSession.sharedInstance().setActive(true)
        }
    }
}

/// Maps a rejected native operation to an RTC error.
func requireVeRtcSuccess(
    _ result: Int32,
    _ operation: String
) throws {
    guard result >= 0 else {
        throw XmaxError(code: .rtcError, message: "VeRTC \(operation) failed (\(result))")
    }
}
