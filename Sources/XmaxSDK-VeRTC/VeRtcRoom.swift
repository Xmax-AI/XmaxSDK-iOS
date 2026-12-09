//
//  VeRtcRoom.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import Foundation
@preconcurrency import VolcEngineRTC
@_spi(RTCAdapter) import XmaxSDK

/// Connects one VeRTC room and resolves participant accounts to native stream IDs.
final class VeRtcRoom: NSObject, RtcRoom, @unchecked Sendable {

    /// The engine coordinating native operations.
    private weak var platform: VeRtcPlatform?

    /// The native room created for this connection.
    private let nativeRoom: ByteRTCRoom

    /// The server-assigned room identifier.
    private let roomID: String

    /// Delivers room events in order outside native callback threads.
    private let callbacks = DispatchQueue(label: "ai.xmax.sdk.vertc.room")

    /// The SDK room event handler.
    private var eventListener: (@Sendable (RtcRoomEvent) -> Void)?

    /// The local RTC account once join has been requested.
    private var userID: String?

    /// Whether this room has released its native resources.
    private var closed = false

    /// The current video publication for each user.
    private var videoStreams: [String: String] = [:]

    /// The native stream IDs of active video subscriptions.
    private var subscribedVideo: [String: String] = [:]

    /// The native sinks for current result bindings.
    private var videoSinks: [String: VeRtcVideoReceiver] = [:]

    /// The shared setup for upright NV12 result frames.
    private let videoConfig: ByteRTCRemoteVideoSinkConfig = {
        let config = ByteRTCRemoteVideoSinkConfig()
        config.position = .afterPostprocess
        config.requiredPixelFormat = .NV12
        config.applyRotation = .rotation0
        return config
    }()

    /// The requested audio subscriptions and available publications.
    private var audio: [String: RemoteAudio] = [:]

    /// The engine's decoded audio observer while installed for this room.
    private var audioReceiver: VeRtcAudioReceiver?

    /// The queue for ordered room messages using VeRTC text packets.
    private lazy var messages = RtcMessageQueue(
        provider: .vertc,
        send: { [weak self] packet in
            guard let self else { throw CancellationError() }
            try self.withPlatform { _ in
                let id = self.nativeRoom.sendMessage(String(decoding: packet, as: UTF8.self))
                guard id > 0 else {
                    throw XmaxError(code: .rtcError, message: "VeRTC sendRoomMessage failed (\(id))")
                }
            }
        },
        onFailure: { [weak self] error in self?.enqueue(.failure(error)) }
    )

    /// Keeps the selected playback volume if audio is published after video.
    private struct RemoteAudio {

        /// The currently published native audio stream.
        var streamID: String?

        /// Whether the SDK wants to receive audio from this user.
        var subscribed = false

        /// The selected playback volume, from 0 to 100.
        var volume: Int32 = 100
    }

    /// Wraps an unjoined VeRTC room.
    init(
        platform: VeRtcPlatform,
        nativeRoom: ByteRTCRoom,
        roomID: String
    ) {
        self.platform = platform
        self.nativeRoom = nativeRoom
        self.roomID = roomID
    }

    /// Installs the event handler for the current room.
    func setEventListener(
        _ listener: (@Sendable (RtcRoomEvent) -> Void)?
    ) {
        platform?.lock.withLock { eventListener = listener }
    }

    /// Joins with the server token and manual publication and subscription.
    func join(
        configuration: RoomJoinConfiguration
    ) throws {
        try withPlatform { _ in
            guard userID == nil, roomID == configuration.roomID,
                case .vertc(let token) = configuration.credentials
            else {
                throw XmaxError(code: .rtcError, message: "Invalid VeRTC room credentials")
            }
            guard configuration.appID == VeRtcPlatform.appID else {
                throw XmaxError(code: .rtcError, message: "Session App ID does not match the VeRTC engine")
            }

            let user = ByteRTCUserInfo()
            user.userId = configuration.userID
            user.extraInfo = ""
            let room = ByteRTCRoomConfig()
            room.profile = .communication
            room.isPublishVideo = false
            room.isPublishAudio = false
            room.isAutoSubscribeVideo = false
            room.isAutoSubscribeAudio = false

            userID = user.userId
            nativeRoom.delegate = self
            let result = nativeRoom.joinRoom(
                token,
                userInfo: user,
                userVisibility: true,
                roomConfig: room
            )
            try requireVeRtcSuccess(result, "joinRoom")
        }
    }

    /// Cancels sending, invalidates frame delivery, and destroys the native room.
    func destroy() {
        guard let platform else { return }
        platform.lock.withLock {
            guard !closed else { return }
            closed = true
            platform.stopExternalAudioPublication()
            eventListener = nil
            messages.close()
            nativeRoom.delegate = nil
            for sink in videoSinks.values { sink.invalidate() }
            videoSinks.removeAll()
            if let audioReceiver {
                audioReceiver.invalidate()
                _ = platform.engine.disableAudioFrameCallback(.remoteUser)
                _ = platform.engine.registerAudioFrameObserver(nil)
                self.audioReceiver = nil
            }
            nativeRoom.destroy()
            platform.didDestroyRoom()
        }
    }

    /// Starts or stops publishing the current external video source.
    func publishLocalVideo(
        _ publish: Bool
    ) throws {
        try withPlatform { _ in
            try requireVeRtcSuccess(nativeRoom.publishStreamVideo(publish), "publishStreamVideo")
        }
    }

    /// Starts pacing after publication and discards pending PCM before unpublishing.
    func publishLocalAudio(
        _ publish: Bool
    ) throws {
        try withPlatform { platform in
            if !publish { platform.stopExternalAudioPublication() }
            try requireVeRtcSuccess(nativeRoom.publishStreamAudio(publish), "publishStreamAudio")
            if publish { platform.startExternalAudioPublication() }
        }
    }

    /// Forwards a timed submission error through the room's existing failure callback.
    func reportExternalAudioFailure(
        _ error: XmaxError
    ) {
        enqueue(.failure(error))
    }

    /// Changes the subscription to the user's current video publication.
    func subscribeRemoteVideo(
        userID: String,
        subscribe: Bool
    ) throws {
        try withPlatform { _ in
            if subscribe {
                guard let streamID = videoStreams[userID] else {
                    throw XmaxError(code: .rtcError, message: "VeRTC video stream is unavailable")
                }
                try requireVeRtcSuccess(
                    nativeRoom.subscribeStreamVideo(streamID, subscribe: true),
                    "subscribeStreamVideo"
                )
                subscribedVideo[userID] = streamID
            } else if let streamID = subscribedVideo[userID] {
                try requireVeRtcSuccess(
                    nativeRoom.subscribeStreamVideo(streamID, subscribe: false),
                    "subscribeStreamVideo"
                )
                subscribedVideo.removeValue(forKey: userID)
            }
        }
    }

    /// Applies the audio subscription now or when the publisher's audio arrives.
    func subscribeRemoteAudio(
        userID: String,
        subscribe: Bool
    ) throws {
        try withPlatform { _ in
            var remote = audio[userID] ?? RemoteAudio()
            if let streamID = remote.streamID {
                try requireVeRtcSuccess(
                    nativeRoom.subscribeStreamAudio(streamID, subscribe: subscribe),
                    "subscribeStreamAudio"
                )
            }
            remote.subscribed = subscribe
            audio[userID] = remote
        }
    }

    /// Applies the playback volume to the current or next audio publication.
    func setRemoteAudioVolume(
        _ volume: Int,
        for userID: String
    ) throws {
        try withPlatform { platform in
            var remote = audio[userID] ?? RemoteAudio()
            let volume = Int32(clamping: volume)
            if let streamID = remote.streamID {
                try requireVeRtcSuccess(
                    platform.engine.setRemoteAudioPlaybackVolume(streamID, volume: volume),
                    "setRemoteAudioPlaybackVolume"
                )
            }
            remote.volume = volume
            audio[userID] = remote
        }
    }

    /// Binds the shared renderer to the current video publication.
    func setRemoteVideoFrameListener(
        _ listener: RtcRemoteVideoFrameListener?,
        for userID: String
    ) throws {
        try withPlatform { platform in
            if let listener {
                guard let streamID = videoStreams[userID] else {
                    throw XmaxError(code: .rtcError, message: "VeRTC video stream is unavailable")
                }
                let sink = VeRtcVideoReceiver(streamID: streamID, listener: listener)
                let result = platform.engine.setRemoteVideoSink(
                    streamID,
                    withSink: sink,
                    withRemoteRenderConfig: videoConfig
                )
                try requireVeRtcSuccess(result, "setRemoteVideoSink")
                videoSinks.updateValue(sink, forKey: userID)?.invalidate()
            } else {
                removeVideoSink(userID: userID, engine: platform.engine)
            }
        }
    }

    /// Observes the user's remote PCM before mixing without changing playback.
    func setRemoteAudioFrameListener(
        _ listener: RtcRemoteAudioFrameListener?,
        for userID: String
    ) throws {
        try withPlatform { platform in
            if audioReceiver == nil, listener != nil {
                let receiver = VeRtcAudioReceiver(roomID: roomID)
                try requireVeRtcSuccess(
                    platform.engine.registerAudioFrameObserver(receiver),
                    "registerAudioFrameObserver"
                )
                let enabled = platform.engine.enableAudioFrameCallback(.remoteUser, format: nil)
                if enabled < 0 { _ = platform.engine.registerAudioFrameObserver(nil) }
                try requireVeRtcSuccess(enabled, "enableAudioFrameCallback")
                audioReceiver = receiver
            }
            audioReceiver?.setListener(
                listener,
                for: userID
            )
            audioReceiver?.setStreamID(
                audio[userID]?.streamID,
                for: userID
            )
        }
    }

    /// Enqueues a complete UTF-8 room message.
    @discardableResult
    func sendRoomMessage(
        _ message: String,
        reportFailure: Bool,
        replacingPendingMessage key: String?
    ) throws -> Task<Void, any Error> {
        try withPlatform { _ in
            try messages.enqueue(
                message,
                reportFailure: reportFailure,
                replacingPendingMessage: key
            )
        }
    }

    /// Discards coalescible messages that have yet to start.
    func discardPendingMessages(
        key: String?
    ) {
        try? withPlatform { _ in messages.discardPendingMessages(key: key) }
    }

    /// Waits for queued messages to be submitted to VeRTC.
    func awaitPendingMessages() async throws {
        let queue = try withPlatform { _ in messages }
        try await queue.flush()
    }

    /// Runs a native operation only while this room owns its resources.
    private func withPlatform<Value>(
        _ action: (VeRtcPlatform) throws -> Value
    ) throws -> Value {
        guard let platform else { throw CancellationError() }
        return try platform.lock.withLock {
            guard !closed else { throw CancellationError() }
            return try action(platform)
        }
    }

    /// Delivers a native event after leaving its callback thread.
    private func enqueue(
        _ event: RtcRoomEvent
    ) {
        callbacks.async { [weak self] in self?.emit(event) }
    }

    /// Forwards an event without holding the lock used by native operations.
    private func emit(
        _ event: RtcRoomEvent
    ) {
        let listener = platform?.lock.withLock { closed ? nil : eventListener }
        listener?(event)
    }

    /// Clears a stale native video sink while the engine lock is held.
    private func removeVideoSink(
        userID: String,
        engine: ByteRTCEngine
    ) {
        guard let sink = videoSinks.removeValue(forKey: userID) else { return }
        sink.invalidate()
        _ = engine.setRemoteVideoSink(
            sink.streamID,
            withSink: nil,
            withRemoteRenderConfig: videoConfig
        )
    }

    /// Reconciles a video publication with the subscription for its user.
    private func updateVideoPublication(
        userID: String,
        streamID: String?,
        published: Bool
    ) {
        let removed: Bool
        do {
            guard let replaced = try withPlatform({ platform -> Bool? in
                let previous = videoStreams[userID]
                if published {
                    guard previous != streamID else { return nil }
                    videoStreams[userID] = streamID
                } else {
                    guard let previous, streamID == nil || streamID == previous else { return nil }
                    videoStreams.removeValue(forKey: userID)
                }
                if let subscribed = subscribedVideo.removeValue(forKey: userID) {
                    _ = nativeRoom.subscribeStreamVideo(subscribed, subscribe: false)
                }
                removeVideoSink(userID: userID, engine: platform.engine)
                return previous != nil
            }) else { return }
            removed = replaced
        } catch { return }
        if removed { emit(.publication(userID: userID, published: false)) }
        if published { emit(.publication(userID: userID, published: true)) }
    }

    /// Restores requested audio when the user publishes or replaces its stream.
    private func updateAudioPublication(
        userID: String,
        streamID: String?,
        published: Bool
    ) {
        do {
            try withPlatform { platform in
                var remote = audio[userID] ?? RemoteAudio()
                let previous = remote.streamID
                if published {
                    guard previous != streamID else { return }
                } else {
                    guard let previous, streamID == nil || previous == streamID else { return }
                }

                remote.streamID = published ? streamID : nil
                audio[userID] = remote
                audioReceiver?.setStreamID(
                    remote.streamID,
                    for: userID
                )
                if remote.subscribed, let previous {
                    _ = nativeRoom.subscribeStreamAudio(previous, subscribe: false)
                }
                if remote.subscribed, let streamID = remote.streamID {
                    try requireVeRtcSuccess(
                        platform.engine.setRemoteAudioPlaybackVolume(streamID, volume: remote.volume),
                        "setRemoteAudioPlaybackVolume"
                    )
                    try requireVeRtcSuccess(
                        nativeRoom.subscribeStreamAudio(streamID, subscribe: true),
                        "subscribeStreamAudio"
                    )
                }
            }
        } catch let error as XmaxError {
            emit(.failure(error))
        } catch {}
    }
}

extension VeRtcRoom: ByteRTCRoomDelegate {

    /// Completes join or forwards a terminal room error.
    func rtcRoom(
        _ room: ByteRTCRoom,
        onRoomStateChangedWithReason roomID: String,
        withUid userID: String,
        state: ByteRTCRoomState,
        reason: ByteRTCRoomStateChangeReason
    ) {
        guard roomID == self.roomID else { return }
        if state == .joinSuccess {
            enqueue(.joined)
        } else if reason != .reconnect {
            enqueue(.failure(XmaxError(code: .rtcError, message: "VeRTC room failed (\(reason.rawValue))")))
        }
    }

    /// Resolves the current video publication before delivering its event.
    func rtcRoom(
        _ room: ByteRTCRoom,
        onUserPublishStreamVideo streamID: String,
        info: ByteRTCStreamInfo,
        isPublish: Bool
    ) {
        guard let userID = publisher(info), !streamID.isEmpty else { return }
        callbacks.async { [weak self] in
            self?.updateVideoPublication(userID: userID, streamID: streamID, published: isPublish)
        }
    }

    /// Resolves audio independently of the order in which media is published.
    func rtcRoom(
        _ room: ByteRTCRoom,
        onUserPublishStreamAudio streamID: String,
        info: ByteRTCStreamInfo,
        isPublish: Bool
    ) {
        guard let userID = publisher(info), !streamID.isEmpty else { return }
        callbacks.async { [weak self] in
            self?.updateAudioPublication(userID: userID, streamID: streamID, published: isPublish)
        }
    }

    /// Clears publications when a participant leaves before unpublishing.
    func rtcRoom(
        _ room: ByteRTCRoom,
        onUserLeave userID: String,
        reason: ByteRTCUserOfflineReason
    ) {
        callbacks.async { [weak self] in
            self?.updateAudioPublication(userID: userID, streamID: nil, published: false)
            self?.updateVideoPublication(userID: userID, streamID: nil, published: false)
        }
    }

    /// Reports terminal video subscription rejections for the current publication.
    func rtcRoom(
        _ room: ByteRTCRoom,
        onVideoSubscribeStateChanged streamID: String,
        info: ByteRTCStreamInfo,
        state: ByteRTCSubscribeState,
        reason: ByteRTCSubscribeStateChangeReason
    ) {
        guard let userID = publisher(info), state == .unsubscribe,
            reason == .noSubscribePermission || reason == .overStreamSubscribeLimit
        else { return }
        callbacks.async { [weak self] in
            guard let self, (try? withPlatform({ _ in subscribedVideo[userID] == streamID })) == true else { return }
            emit(.failure(XmaxError(code: .rtcError, message: "VeRTC video subscription failed (\(reason.rawValue))")))
        }
    }

    /// Reports asynchronous rejection of local video publication.
    func rtcRoom(
        _ room: ByteRTCRoom,
        onVideoPublishStateChanged streamID: String,
        info: ByteRTCStreamInfo,
        state: ByteRTCPublishState,
        reason: ByteRTCPublishStateChangeReason
    ) {
        reportPublishFailure(state: state, reason: reason)
    }

    /// Reports asynchronous rejection of local audio publication.
    func rtcRoom(
        _ room: ByteRTCRoom,
        onAudioPublishStateChanged streamID: String,
        info: ByteRTCStreamInfo,
        state: ByteRTCPublishState,
        reason: ByteRTCPublishStateChangeReason
    ) {
        reportPublishFailure(state: state, reason: reason)
    }

    /// Forwards room broadcasts from the generation service.
    func rtcRoom(
        _ room: ByteRTCRoom,
        onRoomMessageReceived messageID: Int,
        uid: String,
        message: String
    ) {
        enqueue(.message(userID: uid, data: Data(message.utf8)))
    }

    /// Forwards replies addressed directly to the local user.
    func rtcRoom(
        _ room: ByteRTCRoom,
        onUserMessageReceived messageID: Int,
        uid: String,
        message: String
    ) {
        enqueue(.message(userID: uid, data: Data(message.utf8)))
    }

    /// Delivers the local transmit and receive quality ratings.
    func rtcRoom(
        _ room: ByteRTCRoom,
        onNetworkQuality localQuality: ByteRTCNetworkQualityStats,
        remoteQualities: [ByteRTCNetworkQualityStats]
    ) {
        enqueue(.quality(
            uplink: RtcQualityLevel(rawValue: Int(localQuality.txQuality.rawValue)) ?? .unknown,
            downlink: RtcQualityLevel(rawValue: Int(localQuality.rxQuality.rawValue)) ?? .unknown
        ))
    }

    /// Reports uplink statistics for the main video stream.
    func rtcRoom(
        _ room: ByteRTCRoom,
        onLocalStreamStats streamID: String,
        info: ByteRTCStreamInfo,
        stats: ByteRTCLocalStreamStats
    ) {
        let video = stats.videoStats
        guard publisher(info) != nil, video.encodedFrameWidth > 0, video.encodedFrameHeight > 0
        else { return }
        enqueue(.uplinkVideoStatistics(UplinkVideoStatistics(
            width: video.encodedFrameWidth,
            height: video.encodedFrameHeight,
            captureFrameRate: video.inputFrameRate,
            encodeFrameRate: video.encoderOutputFrameRate,
            sendFrameRate: video.sentFrameRate,
            bitrateKbps: Self.bitrate(video.sentKBitrate),
            packetLossPercent: Self.lossPercent(video.videoLossRate)
        )))
    }

    /// Reports downlink statistics only for the user's current video subscription.
    func rtcRoom(
        _ room: ByteRTCRoom,
        onRemoteStreamStats streamID: String,
        info: ByteRTCStreamInfo,
        stats: ByteRTCRemoteStreamStats
    ) {
        let video = stats.videoStats
        guard let userID = publisher(info), video.width > 0, video.height > 0
        else { return }
        let snapshot = DownlinkVideoStatistics(
            userID: userID,
            width: video.width,
            height: video.height,
            decodeFrameRate: video.decoderOutputFrameRate,
            renderFrameRate: video.renderOutputFrameRate,
            bitrateKbps: Self.bitrate(video.receivedKBitrate),
            packetLossPercent: Self.lossPercent(video.videoLossRate),
            endToEndDelayMs: video.e2eDelay >= 0 ? video.e2eDelay : nil
        )
        callbacks.async { [weak self] in
            guard let self, (try? withPlatform({ _ in subscribedVideo[userID] == streamID })) == true else { return }
            emit(.downlinkVideoStatistics(snapshot))
        }
    }

    /// Accepts participant media in this room, excluding screen shares.
    private func publisher(
        _ info: ByteRTCStreamInfo
    ) -> String? {
        guard info.roomId == roomID, !info.isScreen, !info.userId.isEmpty else { return nil }
        return info.userId
    }

    /// Reports rejected publish requests without treating normal unpublish as an error.
    private func reportPublishFailure(
        state: ByteRTCPublishState,
        reason: ByteRTCPublishStateChangeReason
    ) {
        guard state == .unpublish, reason != .unpublish, reason != .publish else { return }
        enqueue(.failure(XmaxError(code: .rtcError, message: "VeRTC publication failed (\(reason.rawValue))")))
    }

    /// Converts a reported loss ratio to a percentage.
    private static func lossPercent(
        _ ratio: Float
    ) -> Int? {
        (0...1).contains(ratio) ? Int((ratio * 100).rounded()) : nil
    }

    /// Rounds a nonnegative bitrate to whole kbps.
    private static func bitrate(
        _ kbps: Float
    ) -> Int? {
        kbps >= 0 ? Int(exactly: kbps.rounded()) : nil
    }
}
