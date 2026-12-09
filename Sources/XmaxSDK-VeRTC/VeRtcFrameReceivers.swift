//
//  VeRtcFrameReceivers.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import CoreMedia
import CoreVideo
import Foundation
#if DEBUG
import OSLog
#endif
@preconcurrency import VolcEngineRTC
@_spi(RTCAdapter) import XmaxSDK

/// Copies decoded frames into buffers owned by the shared renderer.
final class VeRtcVideoReceiver: NSObject, ByteRTCVideoSinkDelegate, @unchecked Sendable {

    /// The native publication associated with this binding.
    let streamID: String

    /// The receiver for owned result frames.
    private let listener: RtcRemoteVideoFrameListener

    /// The pixel buffer pool for callback frames.
    private let copier = RtcPixelBufferCopier()

    /// Serializes binding invalidation with frame delivery checks.
    private let lock = NSLock()

    /// Whether this binding can still deliver frames.
    private var active = true

    #if DEBUG
    /// The logger for the first native callback of each binding.
    private static let logger = Logger(
        subsystem: "ai.xmax.XmaxSDK",
        category: "RTC"
    )

    /// Whether this binding has logged its first native frame.
    private var reportedFirstFrame = false
    #endif

    /// Creates the frame receiver for one native publication.
    init(
        streamID: String,
        listener: @escaping RtcRemoteVideoFrameListener
    ) {
        self.streamID = streamID
        self.listener = listener
    }

    /// Rejects frames from a replaced or closed binding.
    func invalidate() {
        lock.withLock { active = false }
    }

    /// Delivers decoded video and its SEI on the clock shared with remote PCM callbacks.
    func onFrame(
        _ frame: any ByteRTCVideoFrame
    ) {
        let timestamp = CMClockGetTime(CMClockGetHostTimeClock())
        guard lock.withLock({ active }) else { return }
        let pixels = frame.cvpixelbuffer.flatMap(copier.copy)
        let sei = frame.seiData
        let metadata = sei.flatMap(GenerationFrameMetadata.decode)
        #if DEBUG
        let firstFrame = lock.withLock {
            guard active, !reportedFirstFrame else { return false }
            reportedFirstFrame = true
            return true
        }
        if firstFrame {
            let picture = pixels == nil ? "不可用" : "可用"
            let taskID = metadata == nil ? "无" : "有"
            let payload: String
            if let sei, !sei.isEmpty {
                if let text = String(data: sei, encoding: .utf8),
                    text.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil
                {
                    payload = "，SEI 内容 \(text)"
                } else {
                    let hex = sei.map { String(format: "%02x", $0) }.joined(separator: " ")
                    payload = "，SEI 内容（十六进制）\(hex)"
                }
            } else {
                payload = ""
            }
            Self.logger.notice(
                "[Xmax][RTC] VeRTC 首个解码帧 \(frame.width)×\(frame.height)，画面\(picture, privacy: .public)，SEI \(sei?.count ?? 0) 字节，任务 ID \(taskID, privacy: .public)\(payload, privacy: .public)"
            )
        }
        #endif
        guard let pixels, lock.withLock({ active }) else { return }
        listener(
            RealtimeVideoFrame(
                pixelBuffer: pixels,
                presentationTimeStamp: timestamp,
                generationMetadata: metadata
            )
        )
    }
}

/// Delivers per-user PCM before VeRTC mixes it for playback.
final class VeRtcAudioReceiver: NSObject, ByteRTCAudioFrameObserver, @unchecked Sendable {

    /// The room whose main audio streams can deliver frames.
    private let roomID: String

    /// Protects the active stream IDs and listeners on VeRTC audio threads.
    private let lock = NSLock()

    /// The current native audio stream per user.
    private var streams: [String: String] = [:]

    /// The PCM listeners per user.
    private var listeners: [String: RtcRemoteAudioFrameListener] = [:]

    /// Creates the observer for one room.
    init(
        roomID: String
    ) {
        self.roomID = roomID
    }

    /// Updates the stream identity used to reject superseded callback frames.
    func setStreamID(
        _ streamID: String?,
        for userID: String
    ) {
        lock.withLock { streams[userID] = streamID }
    }

    /// Installs or clears a PCM callback for one user.
    func setListener(
        _ listener: RtcRemoteAudioFrameListener?,
        for userID: String
    ) {
        lock.withLock { listeners[userID] = listener }
    }

    /// Clears observers before the native room is destroyed.
    func invalidate() {
        lock.withLock {
            listeners.removeAll()
            streams.removeAll()
        }
    }

    /// Copies a borrowed PCM packet and timestamps it on the video callback clock.
    func onRemoteUserAudioFrame(
        _ streamID: String,
        info: ByteRTCStreamInfo,
        audioFrame: ByteRTCAudioFrame
    ) {
        let timestamp = CMClockGetTime(CMClockGetHostTimeClock()).convertScale(1_000, method: .default)
        guard info.roomId == roomID, !info.isScreen,
            let listener = lock.withLock({ streams[info.userId] == streamID ? listeners[info.userId] : nil })
        else { return }

        let data = audioFrame.buffer.withUnsafeBytes { Data($0) }
        listener(RtcRemoteAudioFrame(
            data: data,
            sampleRate: audioFrame.sampleRate.rawValue,
            channels: audioFrame.channel.rawValue,
            samplesPerChannel: Int(audioFrame.samples),
            renderTimeMs: timestamp.value
        ))
    }

    /// Ignores the local microphone callback.
    func onRecord(
        _ audioFrame: ByteRTCAudioFrame
    ) {}

    /// Ignores the mixed remote audio callback.
    func onPlaybackAudioFrame(
        _ audioFrame: ByteRTCAudioFrame
    ) {}

    /// Ignores the combined local and remote audio callback.
    func onMixedAudioFrame(
        _ audioFrame: ByteRTCAudioFrame
    ) {}

    /// Ignores the combined microphone and file audio callback.
    func onCaptureMixedAudioFrame(
        _ audioFrame: ByteRTCAudioFrame
    ) {}
}
