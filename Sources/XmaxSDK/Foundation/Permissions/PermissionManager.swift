//
//  PermissionManager.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import Foundation

/// Checks camera and microphone permissions granted to the app.
final class PermissionManager: PermissionManaging, Sendable {

    /// The platform authorization client.
    private let authorizationClient: PermissionAuthorizationClient

    /// Creates a media permission manager.
    init(
        authorizationClient: PermissionAuthorizationClient = .live
    ) {
        self.authorizationClient = authorizationClient
    }

    /// Verifies camera authorization.
    ///
    /// - Throws: A camera permission error if access is denied, restricted, or not granted.
    func ensureCameraPermission() async throws {
        try ensurePermission(
            .camera,
            errorCode: .cameraPermissionDenied,
            errorMessage: "Camera permission is unavailable or was denied"
        )
    }

    /// Verifies microphone authorization.
    ///
    /// - Throws: A microphone permission error if access is denied, restricted, or not granted.
    func ensureMicrophonePermission() async throws {
        try ensurePermission(
            .microphone,
            errorCode: .microphonePermissionDenied,
            errorMessage: "Microphone permission is unavailable or was denied"
        )
    }

    /// Checks authorization without initiating a permission prompt.
    ///
    /// - Parameters:
    ///   - permission: The media permission to request.
    ///   - errorCode: The error code for missing authorization.
    ///   - errorMessage: The error message for missing authorization.
    ///
    /// - Throws: The specified permission error if access is restricted, denied, or not granted.
    private func ensurePermission(
        _ permission: MediaPermission,
        errorCode: XmaxErrorCode,
        errorMessage: String
    ) throws {
        guard authorizationClient.authorizationStatus(permission) == .authorized else {
            throw XmaxError(code: errorCode, message: errorMessage)
        }
    }
}
