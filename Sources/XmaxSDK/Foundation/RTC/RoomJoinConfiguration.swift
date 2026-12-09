//
//  RoomJoinConfiguration.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

/// The credentials for joining an RTC room.
@_spi(RTCAdapter)
public struct RoomJoinConfiguration: Equatable, Sendable {

    /// The RTC room identifier to join.
    public let roomID: String

    /// The local RTC user identifier.
    public let userID: String

    /// The RTC application provided by the service.
    public let appID: String

    /// The credentials for the selected provider.
    public let credentials: RtcJoinCredentials

    /// The transport selected for this room.
    var provider: RtcProvider {
        switch credentials {
        case .agora: .agora
        case .trtc: .trtc
        case .vertc: .vertc
        }
    }

    /// Creates the configuration for the built-in Agora application.
    init(
        roomID: String,
        userID: String,
        token: String
    ) {
        self.init(
            roomID: roomID,
            userID: userID,
            appID: RtcEngineManager.defaultAppID,
            credentials: .agora(token: token)
        )
    }

    /// Creates the room configuration using service-provided credentials.
    init(
        roomID: String,
        userID: String,
        appID: String,
        credentials: RtcJoinCredentials
    ) {
        self.roomID = roomID
        self.userID = userID
        self.appID = appID
        self.credentials = credentials
    }
}

/// Provider-specific room authorization.
@_spi(RTCAdapter)
public enum RtcJoinCredentials: Equatable, Sendable {

    /// Agora room token.
    case agora(token: String)

    /// TRTC user signature, room permission key, and optional business identity.
    case trtc(userSig: String, privateMapKey: String, businessUserID: String?)

    /// Volcengine RTC room token.
    case vertc(token: String)
}
