//
//  TrtcRtcRoom.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

#if TRTC
import CoreMedia
import Foundation
@preconcurrency import TXLiteAVSDK_TRTC
@_spi(RTCAdapter) import XmaxSDK

/// Adapts a single native TRTC room and its media callbacks.
final class TrtcRtcRoom: NSObject, RtcRoom, TRTCCloudDelegate, TRTCAudioFrameDelegate, @unchecked Sendable {

    /// The command channel used by Xmax generation signaling.
    private static let commandID = 1

    /// The engine serializing this room's native operations.
    private weak var platform: TrtcRtcPlatform?

    /// The server-assigned string room identifier.
    private let roomID: String

    /// The room's registered event handler.
    private var eventListener: (@Sendable (RtcRoomEvent) -> Void)?

    /// The local RTC account after a join request.
    private var userID: String?

    /// Whether this room has called the native enter API.
    private var entered = false

    /// Whether this room can still deliver events and media.
    private var closed = false

    /// The active video subscription accounts.
    private var videoSubscriptions: Set<String> = []

    /// The native receivers for the current frame bindings.
    private var videoReceivers: [String: TrtcVideoReceiver] = [:]

    /// The audio listeners before remote audio mixing.
    private var audioReceivers: [String: RtcRemoteAudioFrameListener] = [:]

    /// The ordered and rate-limited custom command sender.
    private lazy var messages = RtcMessageQueue(
        provider: .trtc,
        send: { [weak self] packet in
            guard let self else { throw CancellationError() }
            try self.withCloud { cloud in
                guard cloud.sendCustomCmdMsg(
                    Self.commandID,
                    data: packet,
                    reliable: true,
                    ordered: true
                ) else {
                    throw XmaxError(code: .rtcError, message: "TRTC rejected a room command")
                }
            }
        },
        onFailure: { [weak self] error in self?.emit(.failure(error)) }
    )

    /// Creates an unjoined TRTC room.
    init(
        platform: TrtcRtcPlatform,
        roomID: String
    ) {
        self.platform = platform
        self.roomID = roomID
        super.init()
    }

    /// Installs the room's event receiver.
    func setEventListener(
        _ listener: (@Sendable (RtcRoomEvent) -> Void)?
    ) {
        platform?.lock.withLock { eventListener = listener }
    }

    /// Requests entry with the service-provided string-room credentials.
    func join(
        configuration: RoomJoinConfiguration
    ) throws {
        guard let platform else { throw Self.closedError }
        try platform.lock.withLock {
            guard !closed, userID == nil, configuration.roomID == roomID,
                let appID = UInt32(configuration.appID), appID > 0,
                case .trtc(let signature, let permissionKey, _) = configuration.credentials
            else {
                throw XmaxError(code: .rtcError, message: "Invalid TRTC room configuration")
            }

            userID = configuration.userID
            let params = TRTCParams()
            params.sdkAppId = appID
            params.strRoomId = roomID
            params.userId = configuration.userID
            params.userSig = signature
            params.privateMapKey = permissionKey
            params.role = .anchor
            platform.enter(self, params: params)
        }
    }

    /// Starts the native join once the engine has left the previous room.
    func enterNative(
        params: TRTCParams
    ) {
        guard let platform, !closed else { return }
        entered = true
        let cloud = platform.cloud
        cloud.addDelegate(self)
        cloud.setDefaultStreamRecvMode(false, video: false)
        cloud.enableCustomVideoCapture(.big, enable: true)
        cloud.muteLocalVideo(.big, mute: true)
        platform.prepareAudioForJoin()
        cloud.enterRoom(params, appScene: .videoCall)
    }

    /// Stops callbacks and requests native exit.
    func destroy() {
        guard let platform else { return }
        platform.lock.withLock {
            guard !closed else { return }
            closed = true
            eventListener = nil
            messages.close()
            videoReceivers.values.forEach { $0.invalidate() }
            if entered {
                for userID in videoReceivers.keys {
                    _ = platform.cloud.setRemoteVideoRenderDelegate(
                        userID,
                        delegate: nil,
                        pixelFormat: ._NV12,
                        bufferType: .pixelBuffer
                    )
                }
                platform.cloud.setAudioFrameDelegate(nil)
            }
            videoReceivers.removeAll()
            videoSubscriptions.removeAll()
            audioReceivers.removeAll()
            platform.leave(self)
        }
    }

    /// Starts or pauses the custom video publication.
    func publishLocalVideo(
        _ publish: Bool
    ) throws {
        try withCloud { $0.muteLocalVideo(.big, mute: !publish) }
    }

    /// Starts or pauses local audio publication.
    func publishLocalAudio(
        _ publish: Bool
    ) throws {
        try withCloud { $0.muteLocalAudio(!publish) }
    }

    /// Starts or stops decoding the selected user's main video stream.
    func subscribeRemoteVideo(
        userID: String,
        subscribe: Bool
    ) throws {
        try withCloud { cloud in
            if subscribe {
                videoSubscriptions.insert(userID)
                cloud.startRemoteView(userID, streamType: .big, view: nil)
            } else {
                videoSubscriptions.remove(userID)
                cloud.stopRemoteView(userID, streamType: .big)
            }
        }
    }

    /// Starts or stops receiving the selected user's audio.
    func subscribeRemoteAudio(
        userID: String,
        subscribe: Bool
    ) throws {
        try withCloud { $0.muteRemoteAudio(userID, mute: !subscribe) }
    }

    /// Sets the selected result user's playback volume.
    func setRemoteAudioVolume(
        _ volume: Int,
        for userID: String
    ) throws {
        try withCloud { $0.setRemoteAudioVolume(userID, volume: Int32(clamping: volume)) }
    }

    /// Replaces the native receiver for one decoded video subscription.
    func setRemoteVideoFrameListener(
        _ listener: RtcRemoteVideoFrameListener?,
        for userID: String
    ) throws {
        try withCloud { cloud in
            let receiver = listener.map { TrtcVideoReceiver(userID: userID, listener: $0) }
            let result = cloud.setRemoteVideoRenderDelegate(
                userID,
                delegate: receiver,
                pixelFormat: ._NV12,
                bufferType: .pixelBuffer
            )
            guard result == 0 else {
                throw XmaxError(code: .rtcError, message: "TRTC video frame binding failed (\(result))")
            }
            videoReceivers[userID]?.invalidate()
            videoReceivers[userID] = receiver
        }
    }

    /// Sets the selected user's listener for owned PCM samples.
    func setRemoteAudioFrameListener(
        _ listener: RtcRemoteAudioFrameListener?,
        for userID: String
    ) throws {
        try withCloud { cloud in
            audioReceivers[userID] = listener
            cloud.setAudioFrameDelegate(audioReceivers.isEmpty ? nil : self)
        }
    }

    /// Enqueues signaling using TRTC's packet budget.
    func sendRoomMessage(
        _ message: String,
        reportFailure: Bool,
        replacingPendingMessage key: String?
    ) throws -> Task<Void, any Error> {
        try withCloud { _ in
            try messages.enqueue(
                message,
                reportFailure: reportFailure,
                replacingPendingMessage: key
            )
        }
    }

    /// Discards queued, coalescible messages for the specified key.
    func discardPendingMessages(
        key: String?
    ) {
        platform?.lock.withLock { messages.discardPendingMessages(key: key) }
    }

    /// Waits for the currently queued commands to be sent.
    func awaitPendingMessages() async throws {
        let messages = try withCloud { _ in self.messages }
        try await messages.flush()
    }

    /// Reports whether the native join completed.
    func onEnterRoom(
        _ result: Int
    ) {
        if result > 0 {
            guard let platform else { return }
            platform.lock.withLock {
                guard !closed, entered else { return }
                platform.cloud.muteLocalVideo(.big, mute: true)
                platform.cloud.muteLocalAudio(true)
            }
            emit(.joined)
        } else {
            emit(.failure(XmaxError(code: .rtcError, message: "TRTC room join failed (\(result))")))
        }
    }

    /// Finishes native exit before allowing another room to enter.
    func onExitRoom(
        _ reason: Int
    ) {
        guard let platform else { return }
        let listener = platform.lock.withLock {
            let listener = closed ? nil : eventListener
            if !closed {
                platform.cloud.setAudioFrameDelegate(nil)
            }
            entered = false
            platform.didLeave(self)
            destroy()
            return listener
        }
        listener?(.failure(XmaxError(code: .rtcError, message: "TRTC room exited (\(reason))")))
    }

    /// Reports a terminal native RTC error.
    func onError(
        _ errCode: TXLiteAVError,
        errMsg: String?,
        extInfo: [AnyHashable: Any]?
    ) {
        emit(.failure(XmaxError(code: .rtcError, message: "TRTC error (\(errCode.rawValue))")))
    }

    /// Reports result publication changes from another user.
    func onUserVideoAvailable(
        _ userId: String,
        available: Bool
    ) {
        emit(.publication(userID: userId, published: available), sender: userId)
    }

    /// Clears a publication when its owner leaves.
    func onRemoteUserLeaveRoom(
        _ userId: String,
        reason: Int
    ) {
        emit(.publication(userID: userId, published: false), sender: userId)
    }

    /// Forwards one signaling packet to the room decoder.
    func onRecvCustomCmdMsgUserId(
        _ userId: String,
        cmdID: Int,
        seq: UInt32,
        message: Data
    ) {
        guard cmdID == Self.commandID else { return }
        emit(.message(userID: userId, data: message), sender: userId)
    }

    /// Copies subscribed remote PCM before the native callback returns.
    func onRemoteUserAudioFrame(
        _ frame: TRTCAudioFrame,
        userId: String
    ) {
        guard let platform,
            let receiver = platform.lock.withLock({ closed ? nil : audioReceivers[userId] })
        else { return }

        let channels = Int(frame.channels)
        let sampleRate = Int(frame.sampleRate.rawValue)
        guard channels > 0, channels <= 2, sampleRate > 0,
            !frame.data.isEmpty, frame.data.count % (channels * 2) == 0
        else { return }
        let data = frame.data.withUnsafeBytes { Data($0) }
        receiver(RtcRemoteAudioFrame(
            data: data,
            sampleRate: sampleRate,
            channels: channels,
            samplesPerChannel: data.count / (channels * 2),
            renderTimeMs: Int64(clamping: frame.timestamp)
        ))
    }

    /// Reports the local and selected result network quality.
    func onNetworkQuality(
        _ localQuality: TRTCQualityInfo,
        remoteQuality: [TRTCQualityInfo]
    ) {
        let subscribed = platform?.lock.withLock { videoSubscriptions } ?? []
        let result = remoteQuality.first { info in
            info.userId.map { subscribed.contains($0) } ?? false
        }
        emit(.quality(
            uplink: RtcQualityLevel(rawValue: localQuality.quality.rawValue) ?? .unknown,
            downlink: result.flatMap { RtcQualityLevel(rawValue: $0.quality.rawValue) } ?? .unknown
        ))
    }

    /// Maps TRTC main-stream statistics to the shared quality controller.
    func onStatistics(
        _ statistics: TRTCStatistics
    ) {
        if let local = statistics.localStatistics.first(where: { $0.streamType == .big }) {
            emit(.uplinkVideoStatistics(UplinkVideoStatistics(
                width: local.width > 0 ? Int(local.width) : nil,
                height: local.height > 0 ? Int(local.height) : nil,
                sendFrameRate: Int(local.frameRate),
                bitrateKbps: Int(local.videoBitrate),
                packetLossPercent: statistics.upLoss <= 100 ? Int(statistics.upLoss) : nil
            )))
        }
        for remote in statistics.remoteStatistics where remote.streamType == .big {
            emit(.downlinkVideoStatistics(DownlinkVideoStatistics(
                userID: remote.userId,
                width: remote.width > 0 ? Int(remote.width) : nil,
                height: remote.height > 0 ? Int(remote.height) : nil,
                renderFrameRate: Int(remote.frameRate),
                bitrateKbps: Int(remote.videoBitrate),
                packetLossPercent: remote.videoPacketLoss <= 100 ? Int(remote.videoPacketLoss) : nil,
                endToEndDelayMs: Int(remote.point2PointDelay)
            )))
        }
    }

    /// Outputs an event only while this room can accept native callbacks.
    private func emit(
        _ event: RtcRoomEvent,
        sender: String? = nil
    ) {
        let listener: (@Sendable (RtcRoomEvent) -> Void)? = platform?.lock.withLock {
            guard !closed, entered, sender == nil || sender != userID else { return nil }
            return eventListener
        }
        listener?(event)
    }

    /// Runs a native command while this room owns the engine.
    private func withCloud<Value>(
        _ body: (TRTCCloud) throws -> Value
    ) throws -> Value {
        guard let platform else { throw Self.closedError }
        return try platform.lock.withLock {
            guard !closed, entered else { throw Self.closedError }
            return try body(platform.cloud)
        }
    }

    /// The error returned by operations on a closed or unjoined room.
    private static var closedError: XmaxError {
        XmaxError(code: .rtcError, message: "TRTC room is not open")
    }
}

/// Copies decoded frames for a single current native registration.
private final class TrtcVideoReceiver: NSObject, TRTCVideoRenderDelegate, @unchecked Sendable {

    /// The selected publisher's RTC account.
    private let userID: String

    /// The decoded frame callback.
    private let listener: RtcRemoteVideoFrameListener

    /// The pool for copying the vendor's borrowed frame buffers.
    private let copier = RtcPixelBufferCopier()

    /// Protects registration invalidation.
    private let lock = NSLock()

    /// Whether this registration can still deliver frames.
    private var active = true

    /// Creates a receiver for the new subscription binding.
    init(
        userID: String,
        listener: @escaping RtcRemoteVideoFrameListener
    ) {
        self.userID = userID
        self.listener = listener
    }

    /// Discards any callbacks delivered to a replaced binding.
    func invalidate() {
        lock.withLock { active = false }
    }

    /// Sends a valid owned video frame to the shared render pipeline.
    func onRenderVideoFrame(
        _ frame: TRTCVideoFrame,
        userId: String?,
        streamType: TRTCVideoStreamType
    ) {
        guard userId == userID, streamType == .big,
            lock.withLock({ active }), let source = frame.pixelBuffer,
            let pixels = copier.copy(source), lock.withLock({ active })
        else { return }
        listener(RealtimeVideoFrame(
            pixelBuffer: pixels,
            presentationTimeStamp: CMTime(value: Int64(clamping: frame.timestamp), timescale: 1_000)
        ))
    }
}
#endif
