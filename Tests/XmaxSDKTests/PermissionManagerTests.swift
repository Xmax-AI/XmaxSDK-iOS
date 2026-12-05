//
//  PermissionManagerTests.swift
//  XmaxSDK
//  Repo: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/WengYuehTing
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import XCTest
@testable import XmaxSDK

final class PermissionManagerTests: XCTestCase {
    func testAuthorizedPermissionPassesValidation() async throws {
        let manager = PermissionManager(authorizationClient: .init(
            authorizationStatus: { _ in .authorized }
        ))

        try await manager.ensureCameraPermission()
        try await manager.ensureMicrophonePermission()
    }

    func testDeniedCameraPermissionMapsToCameraError() async {
        let manager = PermissionManager(authorizationClient: .init(
            authorizationStatus: { _ in .denied }
        ))

        do {
            try await manager.ensureCameraPermission()
            XCTFail("Expected camera permission to be denied")
        } catch {
            XCTAssertEqual(
                error as? XmaxError,
                XmaxError(
                    code: .cameraPermissionDenied,
                    message: "Camera permission is unavailable or was denied"
                )
            )
        }
    }

    func testRestrictedMicrophonePermissionMapsToMicrophoneError() async {
        let manager = PermissionManager(authorizationClient: .init(
            authorizationStatus: { _ in .restricted }
        ))

        do {
            try await manager.ensureMicrophonePermission()
            XCTFail("Expected microphone permission to be denied")
        } catch {
            XCTAssertEqual(
                error as? XmaxError,
                XmaxError(
                    code: .microphonePermissionDenied,
                    message: "Microphone permission is unavailable or was denied"
                )
            )
        }
    }

    func testCameraPermissionMustBeGrantedBeforeCreation() async {
        let manager = PermissionManager(authorizationClient: .init(
            authorizationStatus: { _ in .notDetermined }
        ))

        do {
            try await manager.ensureCameraPermission()
            XCTFail("Expected missing camera authorization to be rejected")
        } catch {
            XCTAssertEqual((error as? XmaxError)?.code, .cameraPermissionDenied)
        }
    }
}
