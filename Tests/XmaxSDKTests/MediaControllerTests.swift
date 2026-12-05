//
//  MediaControllerTests.swift
//  XmaxSDK
//  Repo: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/WengYuehTing
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import CoreGraphics
import XCTest
@testable import XmaxSDK

@MainActor
final class MediaControllerTests: XCTestCase {
    func testCreateInitializesRTCAndTakesLocalMediaOwnership() async throws {
        let rtcManager = RtcManagingStub()
        let manager = makeManager(rtcManager: rtcManager)

        let stream = try await manager.createLocalCameraStream(
            videoFormat: RealtimeVideoFormat(
                width: 1_024,
                height: 768,
                fps: 30
            ),
            configuration: .init(camera: .position(.front)),
            replacingExistingSource: false
        )

        let ownsStream = await manager.owns(stream)
        let currentTrack = await manager.currentTrack
        let currentVideoFormat = await manager.currentVideoFormat
        XCTAssertTrue(ownsStream)
        XCTAssertTrue(stream.videoTrack === currentTrack)
        XCTAssertEqual(
            currentVideoFormat,
            RealtimeVideoFormat(width: 1_024, height: 768, fps: 30)
        )
        XCTAssertEqual(
            rtcManager.calls,
            [
                .initialize,
                .useExternalVideoSource
            ]
        )
    }

    func testCreateFailureDestroysRTCAndReleasesOwnership() async {
        let expectedError = XmaxError(
            code: .rtcError,
            message: "Failed to initialize RTC"
        )
        let rtcManager = RtcManagingStub(
            initializationError: expectedError
        )
        let manager = makeManager(rtcManager: rtcManager)

        do {
            _ = try await manager.createLocalCameraStream(
                videoFormat: RealtimeVideoFormat(
                    width: 1_024,
                    height: 768,
                    fps: 30
                ),
                configuration: .init(camera: .position(.front)),
                replacingExistingSource: false
            )
            XCTFail("Expected RTC initialization to fail")
        } catch {
            let currentTrack = await manager.currentTrack
            XCTAssertEqual(error as? XmaxError, expectedError)
            XCTAssertNil(currentTrack)
            XCTAssertEqual(rtcManager.calls, [.initialize, .destroy])
        }
    }

    func testStopReleasesCameraPreviewOwnershipAndRTC() async throws {
        let rtcManager = RtcManagingStub()
        let manager = makeManager(rtcManager: rtcManager)
        let stream = try await manager.createLocalCameraStream(
            videoFormat: RealtimeVideoFormat(
                width: 1_024,
                height: 768,
                fps: 30
            ),
            configuration: .init(camera: .position(.front)),
            replacingExistingSource: false
        )

        await manager.stopLocalCameraStream()

        let currentTrack = await manager.currentTrack
        let ownsStream = await manager.owns(stream)
        XCTAssertNil(currentTrack)
        XCTAssertFalse(ownsStream)
        XCTAssertEqual(
            rtcManager.calls.last,
            .destroy
        )
    }

    func testRepeatedStopDestroysRTCOnlyOnce() async throws {
        let rtcManager = RtcManagingStub()
        let capture = CameraCaptureManagingStub()
        let manager = makeManager(rtcManager: rtcManager, captureManager: capture)
        _ = try await manager.createLocalCameraStream(
            videoFormat: RealtimeVideoFormat(
                width: 1_024,
                height: 768,
                fps: 30
            ),
            configuration: .init(camera: .position(.front)),
            replacingExistingSource: false
        )

        async let firstStop: Void = manager.stopLocalCameraStream()
        async let secondStop: Void = manager.stopLocalCameraStream()
        _ = await (firstStop, secondStop)

        XCTAssertEqual(
            rtcManager.calls.filter { $0 == .destroy }.count,
            1
        )
        XCTAssertEqual(
            capture.calls.filter { $0 == .stop }.count,
            1
        )
    }

    func testStopLocalStreamReleasesCurrentSourceAndRTC() async throws {
        let rtcManager = RtcManagingStub()
        let manager = makeManager(rtcManager: rtcManager)
        let stream = try await manager.createLocalCameraStream(
            videoFormat: RealtimeVideoFormat(
                width: 1_024,
                height: 768,
                fps: 30
            ),
            configuration: .init(camera: .position(.front)),
            replacingExistingSource: false
        )

        await manager.stopLocalStream()

        let currentTrack = await manager.currentTrack
        let ownsStream = await manager.owns(stream)
        XCTAssertNil(currentTrack)
        XCTAssertFalse(ownsStream)
        XCTAssertEqual(
            rtcManager.calls.last,
            .destroy
        )
    }

    func testCreateRejectsAnotherActiveLocalMediaSource() async throws {
        let manager = makeManager()
        _ = try await manager.createLocalCameraStream(
            videoFormat: RealtimeVideoFormat(
                width: 1_024,
                height: 768,
                fps: 30
            ),
            configuration: .init(camera: .position(.front)),
            replacingExistingSource: false
        )

        do {
            _ = try await manager.createLocalCameraStream(
                videoFormat: RealtimeVideoFormat(
                    width: 1_024,
                    height: 768,
                    fps: 30
                ),
                configuration: .init(camera: .position(.back)),
                replacingExistingSource: false
            )
            XCTFail("Expected another local media source to be rejected")
        } catch {
            XCTAssertEqual(
                error as? XmaxError,
                XmaxError(
                    code: .invalidConfiguration,
                    message: "Stop the current local media stream before " +
                        "creating another one"
                )
            )
        }
    }

    func testStopCameraThenCreateImageChangesOwnership() async throws {
        let rtcManager = RtcManagingStub()
        let imageFormat = RealtimeVideoFormat(
            width: 832,
            height: 1_472,
            fps: 24
        )
        let imageController = ImageControllingStub(
            resolvedFormat: imageFormat
        )
        let manager = makeManager(
            rtcManager: rtcManager,
            imageController: imageController
        )
        let cameraStream = try await manager.createLocalCameraStream(
            videoFormat: RealtimeVideoFormat(
                width: 1_024,
                height: 768,
                fps: 30
            ),
            configuration: .init(camera: .position(.front)),
            replacingExistingSource: false
        )

        await manager.stopLocalCameraStream()
        let imageStream = try await manager.createLocalImageStream(
            fileURL: URL(fileURLWithPath: "/tmp/reference.png")
        )

        let ownsImageStream = await manager.owns(imageStream)
        let ownsCameraStream = await manager.owns(cameraStream)
        XCTAssertFalse(cameraStream.videoTrack === imageStream.videoTrack)
        XCTAssertEqual(imageStream.videoTrack?.videoFormat, imageFormat)
        XCTAssertTrue(ownsImageStream)
        XCTAssertFalse(ownsCameraStream)
        XCTAssertEqual(
            rtcManager.calls.filter { $0 == .initialize }.count,
            2
        )
        XCTAssertEqual(
            rtcManager.calls.filter { $0 == .destroy }.count,
            1
        )
        XCTAssertFalse(rtcManager.calls.contains(.startAudioCapture))
        XCTAssertEqual(
            imageController.calls,
            [.createFile(URL(fileURLWithPath: "/tmp/reference.png"))]
        )

        await manager.stopLocalCameraStream()
        let trackAfterWrongStop = await manager.currentTrack
        XCTAssertNotNil(trackAfterWrongStop)
        await manager.stopLocalImageStream()
        let trackAfterImageStop = await manager.currentTrack
        XCTAssertNil(trackAfterImageStop)
        XCTAssertEqual(
            rtcManager.calls.filter { $0 == .destroy }.count,
            2
        )
    }

    func testVideoSourceOwnsAudioLifecycleWithoutMicrophonePermission() async throws {
        let rtcManager = RtcManagingStub()
        let permissions = PermissionManagingStub(
            microphoneError: XmaxError(code: .microphonePermissionDenied, message: "Microphone access denied")
        )
        let player = VideoPlayerControllingStub()
        let manager = makeManager(
            rtcManager: rtcManager,
            permissionManager: permissions,
            playerController: player
        )

        let stream = try await manager.createLocalVideoStream(
            fileURL: URL(fileURLWithPath: "/tmp/source.mp4")
        )
        let hasAudio = await manager.hasAudio
        let ownsStream = await manager.owns(stream)
        XCTAssertTrue(hasAudio)
        XCTAssertTrue(ownsStream)
        XCTAssertEqual(permissions.microphoneRequestCount, 0)
        XCTAssertTrue(rtcManager.calls.contains(.startExternalAudioSource))
        XCTAssertFalse(rtcManager.calls.contains(.startAudioCapture))

        await manager.stopLocalVideoStream()
        let hasAudioAfterStop = await manager.hasAudio
        XCTAssertFalse(hasAudioAfterStop)
        XCTAssertEqual(rtcManager.calls.last, .destroy)
    }
}

private extension MediaControllerTests {
    func makeManager(
        rtcManager: RtcManagingStub = RtcManagingStub(),
        permissionManager: PermissionManagingStub = PermissionManagingStub(),
        mediaService: MediaServicingStub = MediaServicingStub(
            resolvedSize: CGSize(width: 1_024, height: 768)
        ),
        captureManager: CameraCaptureManagingStub = CameraCaptureManagingStub(),
        imageController: ImageControllingStub? = nil,
        playerController: VideoPlayerControllingStub? = nil
    ) -> MediaController {
        let cameraController = CameraController(
            rtcManager: rtcManager,
            permissionManager: permissionManager,
            mediaService: mediaService,
            captureManager: captureManager
        )
        let videoController = playerController.map {
            VideoController(
                rtcManager: rtcManager,
                metadataManager: MediaFileMetadataManagingStub(),
                mediaService: mediaService,
                playerController: $0
            )
        }
        return MediaController(
            rtcManager: rtcManager,
            cameraController: cameraController,
            imageController: imageController,
            videoController: videoController
        )
    }
}
