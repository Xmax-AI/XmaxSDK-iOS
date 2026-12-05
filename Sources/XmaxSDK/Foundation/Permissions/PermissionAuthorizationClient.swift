//
//  PermissionAuthorizationClient.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

@preconcurrency import AVFoundation

/// A media permission required by the SDK.
enum MediaPermission: Equatable, Sendable {

    /// Camera capture permission.
    case camera

    /// Microphone capture permission.
    case microphone
}

/// A platform-independent media authorization status.
enum MediaAuthorizationStatus: Sendable {

    /// The user has not made an authorization choice.
    case notDetermined

    /// Access is restricted by the system.
    case restricted

    /// The user denied access.
    case denied

    /// The user granted access.
    case authorized
}

/// An interface for querying media permissions.
struct PermissionAuthorizationClient: Sendable {

    /// Returns the current media authorization status.
    let authorizationStatus:
        @Sendable (
            _ permission: MediaPermission
        ) -> MediaAuthorizationStatus

    /// An AVFoundation media permission client.
    static let live = PermissionAuthorizationClient(
        authorizationStatus: { permission in
            let status = AVCaptureDevice.authorizationStatus(
                for: permission.mediaType
            )

            switch status {
            case .notDetermined:
                return .notDetermined
            case .restricted:
                return .restricted
            case .denied:
                return .denied
            case .authorized:
                return .authorized
            @unknown default:
                return .denied
            }
        }
    )
}

private extension MediaPermission {

    /// The AVFoundation media type for this permission.
    var mediaType: AVMediaType {
        switch self {
        case .camera:
            return .video
        case .microphone:
            return .audio
        }
    }
}
