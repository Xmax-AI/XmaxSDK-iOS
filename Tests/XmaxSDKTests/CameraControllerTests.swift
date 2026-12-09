//
//  CameraControllerTests.swift
//  XmaxSDK
//  Repo: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/WengYuehTing
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import CoreGraphics
import UIKit
import XCTest
@_spi(RTCAdapter) @testable import XmaxSDK

final class CameraControllerTests: XCTestCase {
    func testSelectedMicrophoneRoutesCaptureAndRestoresTheAppPreference() async throws {
        let route = TestMicrophoneRoute()
        let rtc = RtcManagingStub()
        let controller = CameraController(
            rtcManager: rtc,
            permissionManager: PermissionManagingStub(),
            mediaService: MediaService(),
            captureManager: CameraCaptureManagingStub(),
            microphoneRouting: route.routing
        )
        _ = try await controller.createLocalCameraStream(
            videoFormat: RealtimeModel.x2_1.defaultCameraVideoFormat,
            configuration: CameraInputConfiguration(
                camera: nil, microphone: .device(id: "usb"), rotation: .rotation0, mirror: nil, warmupMs: 0
            )
        )
        XCTAssertEqual(route.currentID, "built-in")
        XCTAssertFalse(rtc.calls.contains(.startAudioCapture))

        try controller.startMicrophoneCapture()
        try await controller.waitForMicrophoneInput()
        XCTAssertEqual(route.currentID, "usb")

        try controller.stopMicrophoneCapture()
        XCTAssertEqual(route.currentID, "built-in")
        XCTAssertTrue(rtc.calls.contains(.stopAudioCapture))
        await controller.stopLocalCameraStream()
    }

    func testMicrophoneSwitchDefersUntilCaptureAndRestoresTheAppPreference() async throws {
        let route = TestMicrophoneRoute(preferredID: "headset")
        let rtc = RtcManagingStub()
        let controller = CameraController(
            rtcManager: rtc, permissionManager: PermissionManagingStub(),
            mediaService: MediaService(), captureManager: CameraCaptureManagingStub(),
            microphoneRouting: route.routing
        )
        _ = try await controller.createLocalCameraStream(
            videoFormat: RealtimeModel.x2_1.defaultCameraVideoFormat,
            configuration: .init(microphone: .systemDefault)
        )

        do {
            try await controller.switchMicrophone(deviceId: "missing")
            XCTFail("Expected an unavailable microphone to be rejected")
        } catch {
            XCTAssertEqual((error as? XmaxError)?.code, .invalidConfiguration)
        }
        try await controller.switchMicrophone(deviceId: "usb")
        XCTAssertTrue(route.requestedIDs.isEmpty)
        XCTAssertEqual(route.currentID, "headset")
        XCTAssertFalse(rtc.calls.contains(.startAudioCapture))

        try controller.startMicrophoneCapture()
        try await controller.waitForMicrophoneInput()
        XCTAssertEqual(route.currentID, "usb")

        try await controller.switchMicrophone(deviceId: nil)
        try await controller.switchMicrophone(deviceId: nil)
        XCTAssertEqual(route.currentID, "built-in")
        XCTAssertEqual(route.requestedIDs, ["usb", nil])
        XCTAssertEqual(rtc.calls.filter { $0 == .startAudioCapture }.count, 1)
        XCTAssertFalse(rtc.calls.contains(.stopAudioCapture))

        try controller.stopMicrophoneCapture()
        XCTAssertEqual(route.currentID, "headset")
        try controller.startMicrophoneCapture()
        try await controller.waitForMicrophoneInput()
        XCTAssertEqual(route.currentID, "built-in")
        await controller.stopLocalCameraStream()
        XCTAssertEqual(route.currentID, "headset")
    }

    func testLiveMicrophoneSwitchRestoresPreviousInputIfRoutingTimesOut() async throws {
        let route = TestMicrophoneRoute(blockedDeviceID: "headset")
        let rtc = RtcManagingStub()
        let controller = CameraController(
            rtcManager: rtc, permissionManager: PermissionManagingStub(),
            mediaService: MediaService(), captureManager: CameraCaptureManagingStub(),
            microphoneRouting: route.routing
        )
        _ = try await controller.createLocalCameraStream(
            videoFormat: RealtimeModel.x2_1.defaultCameraVideoFormat,
            configuration: .init(microphone: .device(id: "usb"))
        )
        try controller.startMicrophoneCapture()
        try await controller.waitForMicrophoneInput()

        do {
            try await controller.switchMicrophone(deviceId: "headset")
            XCTFail("Expected the microphone route confirmation to fail")
        } catch {
            XCTAssertEqual((error as? XmaxError)?.code, .mediaError)
        }
        XCTAssertEqual(route.currentID, "usb")
        XCTAssertEqual(route.preferredID, "usb")
        try await controller.switchMicrophone(deviceId: "usb")
        XCTAssertEqual(route.requestedIDs, ["usb", "headset", "usb"])
        XCTAssertFalse(rtc.calls.contains(.stopAudioCapture))

        await controller.stopLocalCameraStream()
        XCTAssertEqual(route.currentID, "built-in")
    }

    func testManualRotationIsAppliedInPlaceAndSurvivesCaptureChanges() async throws {
        let capture = CameraCaptureManagingStub()
        let controller = CameraController(
            rtcManager: RtcManagingStub(), permissionManager: PermissionManagingStub(),
            mediaService: MediaService(model: .x2_1), captureManager: capture
        )
        let initial = RealtimeModel.x2_1.defaultCameraVideoFormat
        let local = try await controller.createLocalCameraStream(
            videoFormat: initial,
            configuration: .init(camera: .position(.front), rotation: .rotation90)
        )
        let track = try XCTUnwrap(local.videoTrack)
        let initialCalls = capture.calls

        try await controller.setCameraRotation(rotation: .rotation270)
        try await controller.setCameraRotation(rotation: .rotation270)
        XCTAssertEqual(capture.calls, initialCalls + [.setRotation(.rotation270)])
        XCTAssertEqual(capture.options?.rotation, .rotation270)
        XCTAssertEqual(track.videoFormat, initial)

        let switched = try await controller.switchCamera(.position(.back))
        XCTAssertTrue(switched.videoTrack === track)
        XCTAssertEqual(capture.options?.rotation, .rotation270)
        let changed = initial.resized(width: 1920, height: 1080)
        try await controller.updateVideoFormat(changed)
        XCTAssertEqual(capture.options?.rotation, .rotation270)
        XCTAssertTrue(controller.currentTrack === track)
        XCTAssertEqual(track.videoFormat, changed)
        await controller.stopLocalCameraStream()
    }

    func testUpdatingFormatWaitsForFirstFrameAndRetainsTheTrack() async throws {
        let waiting = expectation(description: "Replacement camera starts")
        let (firstFrame, captured) = AsyncStream<Void>.makeStream()
        defer { captured.finish() }
        let capture = CameraCaptureManagingStub(startHandler: { format, _ in
            guard format.width == 1920 else { return }
            waiting.fulfill()
            var iterator = firstFrame.makeAsyncIterator()
            guard await iterator.next() != nil else { throw CancellationError() }
        })
        let controller = CameraController(
            rtcManager: RtcManagingStub(), permissionManager: PermissionManagingStub(),
            mediaService: MediaService(model: .x2_1), captureManager: capture
        )
        let stream = try await controller.createLocalCameraStream(
            videoFormat: RealtimeModel.x2_1.defaultCameraVideoFormat,
            configuration: .init(camera: .position(.back), rotation: .rotation90, mirror: true)
        )
        try await controller.updateOrientation(.portrait)
        let format = RealtimeVideoFormat(
            width: 1920, height: 1080, fps: 24,
            minimumBitrate: 1500, maximumBitrate: 3000, encoderPreference: .maintainFramerate
        )
        let track = try XCTUnwrap(stream.videoTrack)
        let update = Task { try await controller.updateVideoFormat(format) }
        await fulfillment(of: [waiting], timeout: 2)
        XCTAssertEqual(track.videoFormat, RealtimeModel.x2_1.defaultCameraVideoFormat)
        try capture.emitFrame(Self.testFrame())
        captured.yield(())
        try await update.value

        XCTAssertTrue(track === controller.currentTrack)
        XCTAssertEqual(track.videoFormat, format)
        XCTAssertEqual(track.position, .back)
        XCTAssertEqual(capture.options?.rotation, .rotation90)
        XCTAssertEqual(capture.options?.mirrored, true)
        XCTAssertEqual(Array(capture.calls.suffix(2)), [
            .stop,
            .start(try VideoFormat(width: 1920, height: 1080, pixelFormat: .nv12), 24, .back)
        ])
        let calls = capture.calls
        try await controller.updateVideoFormat(format)
        XCTAssertEqual(capture.calls, calls)

        try await controller.updateOrientation(.portrait)
        XCTAssertEqual(track.videoFormat, format)
        try await controller.updateOrientation(.landscapeLeft)
        XCTAssertEqual(track.videoFormat, format.resized(width: 1080, height: 1920))
        XCTAssertEqual(capture.calls.filter { $0 == .stop }.count, 1)
        await controller.stopLocalCameraStream()
    }

    func testUnsupportedUpdatePreservesPreviewWithoutChangingCapture() async throws {
        let capture = CameraCaptureManagingStub()
        let controller = CameraController(
            rtcManager: RtcManagingStub(), permissionManager: PermissionManagingStub(),
            mediaService: MediaService(model: .x2_1), captureManager: capture
        )
        let original = RealtimeModel.x2_1.defaultCameraVideoFormat
        let stream = try await controller.createLocalCameraStream(
            videoFormat: original,
            configuration: .init(camera: .position(.front))
        )
        let calls = capture.calls
        do {
            try await controller.updateVideoFormat(RealtimeVideoFormat(width: 720, height: 1280, fps: 30))
            XCTFail("Expected unsupported dimensions to fail")
        } catch {
            XCTAssertEqual((error as? XmaxError)?.code, .invalidConfiguration)
        }
        XCTAssertEqual(stream.videoTrack?.videoFormat, original)
        XCTAssertEqual(capture.calls, calls)
        await controller.stopLocalCameraStream()
    }

    func testCreationAndUpdateRejectInputAboveThirtyFPS() async throws {
        let capture = CameraCaptureManagingStub()
        let rtc = RtcManagingStub()
        let controller = CameraController(
            rtcManager: rtc, permissionManager: PermissionManagingStub(),
            mediaService: MediaService(model: .x2_1), captureManager: capture
        )
        let tooFast = RealtimeVideoFormat(width: 1080, height: 1920, fps: 31)
        XCTAssertNoThrow(try tooFast.validate())

        do {
            _ = try await controller.createLocalCameraStream(
                videoFormat: tooFast,
                configuration: .init(camera: .position(.front))
            )
            XCTFail("Expected camera creation above 30 fps to fail")
        } catch {
            XCTAssertEqual((error as? XmaxError)?.code, .invalidConfiguration)
        }
        XCTAssertTrue(capture.calls.isEmpty)
        XCTAssertTrue(rtc.calls.isEmpty)
        XCTAssertNil(controller.currentTrack)

        let original = RealtimeModel.x2_1.defaultCameraVideoFormat
        let stream = try await controller.createLocalCameraStream(
            videoFormat: original,
            configuration: .init(camera: .position(.front))
        )
        let calls = capture.calls
        do {
            try await controller.updateVideoFormat(tooFast)
            XCTFail("Expected camera update above 30 fps to fail")
        } catch {
            XCTAssertEqual((error as? XmaxError)?.code, .invalidConfiguration)
        }
        XCTAssertEqual(stream.videoTrack?.videoFormat, original)
        XCTAssertEqual(capture.calls, calls)
        await controller.stopLocalCameraStream()
    }

    func testFailedCaptureUpdateRestoresPreviousCaptureAndTrack() async throws {
        let firstFrameError = XmaxError(code: .mediaError, message: "Timed out waiting for the first camera frame")
        let capture = CameraCaptureManagingStub(startHandler: { format, _ in
            if format.width == 1920 { throw firstFrameError }
        })
        let controller = CameraController(
            rtcManager: RtcManagingStub(), permissionManager: PermissionManagingStub(),
            mediaService: MediaService(model: .x2_1), captureManager: capture
        )
        let original = RealtimeModel.x2_1.defaultCameraVideoFormat
        let stream = try await controller.createLocalCameraStream(
            videoFormat: original,
            configuration: .init(camera: .position(.front))
        )
        do {
            try await controller.updateVideoFormat(RealtimeVideoFormat(width: 1920, height: 1080, fps: 30))
            XCTFail("Expected capture update to fail")
        } catch {
            XCTAssertEqual(error as? XmaxError, firstFrameError)
        }
        XCTAssertTrue(stream.videoTrack === controller.currentTrack)
        XCTAssertEqual(stream.videoTrack?.videoFormat, original)
        let portrait = try VideoFormat(width: 1080, height: 1920, pixelFormat: .nv12)
        let landscape = try VideoFormat(width: 1920, height: 1080, pixelFormat: .nv12)
        XCTAssertEqual(capture.calls, [
            .start(portrait, 30, .front),
            .stop,
            .start(landscape, 30, .front),
            .stop,
            .start(portrait, 30, .front)
        ])
        await controller.stopLocalCameraStream()
    }

    func testCancellingFormatUpdateRestoresPreviousCapture() async throws {
        let waiting = expectation(description: "Replacement waits for its first frame")
        let (firstFrame, captured) = AsyncStream<Void>.makeStream()
        defer { captured.finish() }
        let capture = CameraCaptureManagingStub(startHandler: { format, _ in
            guard format.width == 1920 else { return }
            waiting.fulfill()
            var iterator = firstFrame.makeAsyncIterator()
            guard await iterator.next() != nil else { throw CancellationError() }
        })
        let controller = CameraController(
            rtcManager: RtcManagingStub(), permissionManager: PermissionManagingStub(),
            mediaService: MediaService(model: .x2_1), captureManager: capture
        )
        let original = RealtimeModel.x2_1.defaultCameraVideoFormat
        let stream = try await controller.createLocalCameraStream(videoFormat: original, configuration: .init())
        let track = try XCTUnwrap(stream.videoTrack)
        let update = Task { try await controller.updateVideoFormat(original.resized(width: 1920, height: 1080)) }
        await fulfillment(of: [waiting], timeout: 2)
        update.cancel()
        do {
            try await update.value
            XCTFail("Expected the format update to be cancelled")
        } catch is CancellationError {
            XCTAssertTrue(track === controller.currentTrack)
            XCTAssertEqual(track.videoFormat, original)
            XCTAssertEqual(capture.calls.last, .start(
                try VideoFormat(width: 1080, height: 1920, pixelFormat: .nv12), 30, .front
            ))
        }
        await controller.stopLocalCameraStream()
    }

    func testCameraOrientationSwapsBucketDimensionsAndPreservesEncodingConfiguration() async throws {
        let capture = CameraCaptureManagingStub()
        let controller = CameraController(
            rtcManager: RtcManagingStub(),
            permissionManager: PermissionManagingStub(),
            mediaService: MediaService(model: .x2_1),
            captureManager: capture
        )
        let portrait = RealtimeVideoFormat(
            width: 1080, height: 1920, fps: 30,
            minimumBitrate: 1500, maximumBitrate: 3000, encoderPreference: .maintainFramerate
        )
        let stream = try await controller.createLocalCameraStream(
            videoFormat: portrait,
            configuration: .init(camera: .position(.front))
        )
        try await controller.updateOrientation(.portrait)

        for orientation in [CameraOrientation.landscapeLeft, .landscapeRight] {
            try await controller.updateOrientation(orientation)
            XCTAssertEqual(stream.videoTrack?.videoFormat, portrait.resized(width: 1920, height: 1080))
            XCTAssertEqual(
                capture.calls.last,
                .updateOrientation(orientation, try VideoFormat(width: 1920, height: 1080, pixelFormat: .nv12))
            )
        }

        try await controller.updateOrientation(.portrait)
        XCTAssertEqual(stream.videoTrack?.videoFormat, portrait)
        XCTAssertFalse(capture.calls.contains(.stop))
        await controller.stopLocalCameraStream()
    }

    func testBucketCameraPreservesResolutionAndEncodingOptions() async throws {
        for (width, height) in [(1920, 1080), (1080, 1920), (1408, 1408), (1152, 1536), (1536, 1152)] {
            let capture = CameraCaptureManagingStub()
            let controller = CameraController(
                rtcManager: RtcManagingStub(),
                permissionManager: PermissionManagingStub(),
                mediaService: MediaService(model: .x2_1),
                captureManager: capture
            )
            let requested = RealtimeVideoFormat(
                width: width, height: height, fps: 30,
                minimumBitrate: 1500, maximumBitrate: 3000, encoderPreference: .maintainFramerate
            )
            let stream = try await controller.createLocalCameraStream(
                videoFormat: requested,
                configuration: .init(camera: .position(.front))
            )

            XCTAssertEqual(stream.videoTrack?.videoFormat, requested)
            XCTAssertEqual(capture.calls, [.start(try VideoFormat(width: width, height: height, pixelFormat: .nv12), 30, .front)])
            await controller.stopLocalCameraStream()
        }
    }

    func testUnsupportedBucketCameraFailsBeforePermissionAndCapture() async {
        let capture = CameraCaptureManagingStub()
        let permissions = PermissionManagingStub()
        let rtc = RtcManagingStub()
        let controller = CameraController(
            rtcManager: rtc,
            permissionManager: permissions,
            mediaService: MediaService(model: .x2_1),
            captureManager: capture
        )
        do {
            _ = try await controller.createLocalCameraStream(
                videoFormat: RealtimeVideoFormat(width: 832, height: 1472, fps: 24),
                configuration: .init(camera: .position(.front))
            )
            XCTFail("Expected unsupported resolution to fail")
        } catch {
            XCTAssertEqual((error as? XmaxError)?.code, .invalidConfiguration)
        }

        XCTAssertEqual(permissions.cameraRequestCount, 0)
        XCTAssertTrue(capture.calls.isEmpty)
        XCTAssertTrue(rtc.calls.isEmpty)
        XCTAssertNil(controller.currentTrack)
    }

    func testCameraPreservesEncodingOptionsAfterSizeResolution() async throws {
        let capture = CameraCaptureManagingStub()
        let rtc = RtcManagingStub()
        let controller = CameraController(
            rtcManager: rtc,
            permissionManager: PermissionManagingStub(),
            mediaService: MediaServicingStub(resolvedSize: CGSize(width: 896, height: 672)),
            captureManager: capture
        )
        let requested = RealtimeVideoFormat(
            width: 640, height: 480, fps: 25,
            minimumBitrate: 1500, maximumBitrate: 3000, encoderPreference: .maintainFramerate
        )
        let stream = try await controller.createLocalCameraStream(
            videoFormat: requested,
            configuration: .init(camera: .position(.front))
        )
        XCTAssertEqual(stream.videoTrack?.videoFormat, RealtimeVideoFormat(
            width: 896, height: 672, fps: 25,
            minimumBitrate: 1500, maximumBitrate: 3000, encoderPreference: .maintainFramerate
        ))
        XCTAssertEqual(capture.calls, [.start(try VideoFormat(width: 896, height: 672, pixelFormat: .nv12), 25, .front)])
        XCTAssertEqual(rtc.calls, [.useExternalVideoSource])
        await controller.stopLocalCameraStream()
    }

    func testCreateStartsSystemCaptureAndRegistersLocalTrack() async throws {
        let rtc = RtcManagingStub()
        let capture = CameraCaptureManagingStub()
        let permissions = PermissionManagingStub()
        let controller = makeManager(rtcManager: rtc, permissionManager: permissions, captureManager: capture)
        let stream = try await controller.createLocalCameraStream(
            videoFormat: RealtimeVideoFormat(width: 1024, height: 768, fps: 30),
            configuration: .init(camera: .position(.front))
        )
        XCTAssertEqual(permissions.cameraRequestCount, 1)
        XCTAssertEqual(permissions.microphoneRequestCount, 0)
        XCTAssertFalse(controller.hasMicrophoneInput)
        XCTAssertEqual(stream.id, StreamID.local.rawValue)
        XCTAssertEqual(stream.videoTrack?.id, "video0")
        XCTAssertEqual(stream.videoTrack?.position, .front)
        XCTAssertTrue(stream.videoTrack === controller.currentTrack)
        let track = try XCTUnwrap(stream.videoTrack)
        let hasBinding = await MainActor.run { VideoRenderRegistry.binding(for: track) != nil }
        XCTAssertTrue(hasBinding)
        XCTAssertEqual(rtc.calls, [.useExternalVideoSource])
        await controller.stopLocalCameraStream()
    }

    func testCreateRejectsSecondActiveCameraStream() async throws {
        let capture = CameraCaptureManagingStub()
        let controller = makeManager(captureManager: capture)
        _ = try await controller.createLocalCameraStream(
            videoFormat: RealtimeVideoFormat(width: 1024, height: 768, fps: 30),
            configuration: .init(camera: .position(.front))
        )
        do {
            _ = try await controller.createLocalCameraStream(
                videoFormat: RealtimeVideoFormat(width: 1024, height: 768, fps: 30),
                configuration: .init(camera: .position(.back))
            )
            XCTFail("Expected duplicate stream to fail")
        } catch {
            XCTAssertEqual((error as? XmaxError)?.code, .invalidConfiguration)
        }
        XCTAssertEqual(capture.calls.count, 1)
        await controller.stopLocalCameraStream()
    }

    func testCreateRollsBackWhenSystemCaptureFails() async {
        let error = XmaxError(code: .mediaError, message: "Capture failed")
        let capture = CameraCaptureManagingStub(startError: error)
        let controller = makeManager(captureManager: capture)
        do {
            _ = try await controller.createLocalCameraStream(
                videoFormat: RealtimeVideoFormat(width: 1024, height: 768, fps: 30),
                configuration: .init(camera: .position(.front))
            )
            XCTFail("Expected capture failure")
        } catch {
            XCTAssertEqual((error as? XmaxError)?.code, .mediaError)
        }
        XCTAssertNil(controller.currentTrack)
        XCTAssertEqual(capture.calls.last, .stop)
    }

    func testSwitchCameraWaitsForNewLensAndPreservesTrack() async throws {
        let waiting = expectation(description: "Replacement camera starts")
        let (firstFrame, captured) = AsyncStream<Void>.makeStream()
        defer { captured.finish() }
        let capture = CameraCaptureManagingStub(startHandler: { _, camera in
            guard camera.id == "back" else { return }
            waiting.fulfill()
            var iterator = firstFrame.makeAsyncIterator()
            guard await iterator.next() != nil else { throw CancellationError() }
        })
        let controller = makeManager(captureManager: capture)
        let format = RealtimeVideoFormat(width: 1024, height: 768, fps: 30)
        let original = try await controller.createLocalCameraStream(
            videoFormat: format,
            configuration: .init(camera: .position(.front), rotation: .rotation90)
        )
        let track = try XCTUnwrap(original.videoTrack)
        let switching = Task { try await controller.switchCamera(.position(.back)) }
        await fulfillment(of: [waiting], timeout: 2)
        XCTAssertEqual(track.cameraDevice?.id, "front")
        try capture.emitFrame(Self.testFrame())
        captured.yield(())

        let switched = try await switching.value
        XCTAssertTrue(track === switched.videoTrack)
        XCTAssertEqual(track.cameraDevice?.id, "back")
        XCTAssertEqual(track.videoFormat, format)
        XCTAssertEqual(capture.options?.mirrored, false)
        XCTAssertEqual(capture.options?.rotation, .rotation90)
        let output = try VideoFormat(width: 1024, height: 768, pixelFormat: .nv12)
        XCTAssertEqual(capture.calls, [.start(output, 30, .front), .stop, .start(output, 30, .back)])
        await controller.stopLocalCameraStream()
    }

    func testFailedCameraSwitchRestoresOriginalLens() async throws {
        let timeout = XmaxError(code: .mediaError, message: "Timed out waiting for the first camera frame")
        let capture = CameraCaptureManagingStub(startHandler: { _, camera in
            if camera.id == "back" { throw timeout }
        })
        let controller = makeManager(captureManager: capture)
        let format = RealtimeVideoFormat(width: 1024, height: 768, fps: 30)
        let original = try await controller.createLocalCameraStream(
            videoFormat: format,
            configuration: .init(camera: .position(.front))
        )
        let track = try XCTUnwrap(original.videoTrack)

        do {
            _ = try await controller.switchCamera(.device(id: "back"))
            XCTFail("Expected switch failure")
        } catch {
            XCTAssertEqual(error as? XmaxError, timeout)
        }

        XCTAssertTrue(track === controller.currentTrack)
        XCTAssertEqual(track.cameraDevice?.id, "front")
        XCTAssertEqual(track.videoFormat, format)
        XCTAssertEqual(capture.options?.camera.id, "front")
        XCTAssertEqual(capture.options?.mirrored, true)
        let output = try VideoFormat(width: 1024, height: 768, pixelFormat: .nv12)
        XCTAssertEqual(capture.calls, [
            .start(output, 30, .front), .stop, .start(output, 30, .back), .stop, .start(output, 30, .front)
        ])
        await controller.stopLocalCameraStream()
    }

    @MainActor
    func testPreviewUsesSDKRendererAndStopDropsLateFrames() async throws {
        let capture = CameraCaptureManagingStub()
        let rtc = RtcManagingStub()
        let recorder = CameraFrameRecorder()
        let controller = makeManager(
            rtcManager: rtc, captureManager: capture,
            videoFrameListener: { recorder.append($0) }
        )
        let stream = try await controller.createLocalCameraStream(
            videoFormat: RealtimeVideoFormat(width: 1024, height: 768, fps: 30),
            configuration: .init(camera: .position(.front))
        )
        let track = try XCTUnwrap(stream.videoTrack)
        let binding = try XCTUnwrap(VideoRenderRegistry.binding(for: track))
        let view = XmaxRealtimeVideoView()
        let ready = expectation(description: "Camera preview ready")
        var previewIsCurrent: (@Sendable () -> Bool)?
        controller.setPreviewReadyHandler { isCurrent in
            previewIsCurrent = isCurrent
            ready.fulfill()
        }
        try binding.attach(to: view, contentMode: .fit)
        let frame = try Self.testFrame()
        let lateListener = capture.currentFrameListener
        try capture.emitFrame(frame)
        await fulfillment(of: [ready], timeout: 2)
        XCTAssertEqual(recorder.frames, [frame])
        XCTAssertEqual(previewIsCurrent?(), true)

        await controller.stopLocalCameraStream()
        XCTAssertEqual(previewIsCurrent?(), false)
        try lateListener?(frame)
        XCTAssertEqual(recorder.frames, [frame])
        XCTAssertNil(controller.currentTrack)
        XCTAssertNil(VideoRenderRegistry.binding(for: track))
        XCTAssertEqual(capture.calls.last, .stop)
    }

    @MainActor
    func testCameraFramesUploadWithIndicesOnlyDuringGeneration() async throws {
        let rtc = RtcManagingStub()
        let capture = CameraCaptureManagingStub()
        let streamController = StreamController(rtcManager: rtc)
        try streamController.configureRoom(roomID: "room", botName: "bot")
        let controller = makeManager(
            rtcManager: rtc, captureManager: capture,
            videoFrameListener: { try streamController.pushLocalVideoFrame($0) }
        )
        _ = try await controller.createLocalCameraStream(
            videoFormat: RealtimeVideoFormat(width: 1024, height: 768, fps: 30),
            configuration: .init(camera: .position(.front))
        )
        let frame = try Self.testFrame()
        try capture.emitFrame(frame)
        let taskID = XmaxRealtimeGenerationManager.createTaskID()
        try await streamController.connect(connection: RealtimeSessionConnection(
            roomID: "room", userID: "user", token: "token", botName: "bot"
        ), includeLocalAudio: false, ensureActive: {})
        let confirmation = try await streamController.beginGeneration(
            taskID: taskID, videoFormat: RealtimeVideoFormat(width: 1024, height: 1920, fps: 30),
            context: RealtimeContext(prompt: "test")
        )
        try capture.emitFrame(frame)
        try capture.emitFrame(frame.updating(timestampUs: frame.timestampUs + 33333))
        rtc.emitRemoteVideoAvailable(stream: RemoteStream(roomID: "room", userID: "bot"))
        try await confirmation.value
        _ = await streamController.stopStreamGeneration(taskID: taskID)
        try capture.emitFrame(frame)
        XCTAssertEqual(rtc.calls.filter { $0 == .pushExternalVideoFrame }.count, 2)
        XCTAssertFalse(capture.calls.contains(.stop))
        await controller.stopLocalCameraStream()
    }

    static func testFrame() throws -> VideoFrame {
        try VideoFrame(
            format: VideoFormat(width: 2, height: 2, pixelFormat: .nv12),
            timestampUs: 123456,
            planes: [
                VideoFramePlane(data: Data(repeating: 16, count: 4), stride: 2),
                VideoFramePlane(data: Data(repeating: 128, count: 2), stride: 2)
            ]
        )
    }
}

final class TestMicrophoneRoute: @unchecked Sendable {
    private let lock = NSLock()
    private let blockedDeviceID: String?
    private var selectedID: String?
    private var activeID: String
    private var history: [String?] = []

    init(preferredID: String? = "built-in", blockedDeviceID: String? = nil) {
        self.blockedDeviceID = blockedDeviceID
        selectedID = preferredID
        activeID = preferredID ?? "built-in"
    }

    var preferredID: String? { lock.withLock { selectedID } }
    var currentID: String { lock.withLock { activeID } }
    var requestedIDs: [String?] { lock.withLock { history } }

    var routing: MicrophoneInputRouting {
        MicrophoneInputRouting(
            availableIDs: { ["built-in", "usb", "headset"] },
            preferredID: { self.preferredID },
            activeID: { self.currentID },
            setPreferredID: { id in
                self.lock.withLock {
                    self.history.append(id)
                    self.selectedID = id
                    if id == nil || id != self.blockedDeviceID {
                        self.activeID = id ?? "built-in"
                    }
                }
            }
        )
    }
}

extension CameraControllerTests {
    func testMicrophonePermissionDoesNotStartCaptureDuringPreview() async throws {
        let rtcManager = RtcManagingStub()
        let permissions = PermissionManagingStub()
        let controller = makeManager(
            rtcManager: rtcManager,
            permissionManager: permissions
        )
        _ = try await controller.createLocalCameraStream(
            videoFormat: RealtimeVideoFormat(width: 1024, height: 768, fps: 24),
            configuration: .init(camera: .position(.front), microphone: .systemDefault)
        )

        XCTAssertEqual(permissions.microphoneRequestCount, 1)
        XCTAssertTrue(controller.hasMicrophoneInput)
        XCTAssertFalse(rtcManager.calls.contains(.startAudioCapture))
        await controller.stopLocalCameraStream()
        XCTAssertFalse(controller.hasMicrophoneInput)
        XCTAssertFalse(rtcManager.calls.contains(.stopAudioCapture))
    }

    func testDeniedMicrophonePermissionDoesNotStartCameraOrAudio() async {
        let expectedError = XmaxError(
            code: .microphonePermissionDenied,
            message: "Microphone access denied"
        )
        let rtcManager = RtcManagingStub()
        let controller = makeManager(
            rtcManager: rtcManager,
            permissionManager: PermissionManagingStub(microphoneError: expectedError)
        )
        do {
            _ = try await controller.createLocalCameraStream(
                videoFormat: RealtimeVideoFormat(width: 1024, height: 768, fps: 24),
                configuration: .init(camera: .position(.front), microphone: .systemDefault)
            )
            XCTFail("Expected microphone permission to be denied")
        } catch {
            XCTAssertEqual(error as? XmaxError, expectedError)
        }
        XCTAssertNil(controller.currentTrack)
        XCTAssertFalse(controller.hasMicrophoneInput)
        XCTAssertTrue(rtcManager.calls.isEmpty)
    }

    func testMicrophoneCaptureIsIdempotentAndCameraStopReleasesIt() async throws {
        let rtcManager = RtcManagingStub()
        let controller = makeManager(rtcManager: rtcManager)
        _ = try await controller.createLocalCameraStream(
            videoFormat: RealtimeVideoFormat(width: 1024, height: 768, fps: 24),
            configuration: .init(camera: .position(.front), microphone: .systemDefault)
        )
        try controller.startMicrophoneCapture()
        try controller.startMicrophoneCapture()
        try controller.stopMicrophoneCapture()
        try controller.stopMicrophoneCapture()
        try controller.startMicrophoneCapture()
        _ = try await controller.switchCamera(.position(.back))
        await controller.stopLocalCameraStream()

        XCTAssertEqual(
            rtcManager.calls.filter { $0 == .startAudioCapture || $0 == .stopAudioCapture },
            [.startAudioCapture, .stopAudioCapture, .startAudioCapture, .stopAudioCapture]
        )
    }
}

private extension CameraControllerTests {
    func makeManager(
        rtcManager: RtcManagingStub = RtcManagingStub(),
        permissionManager: PermissionManagingStub = PermissionManagingStub(),
        mediaService: MediaServicingStub = MediaServicingStub(
            resolvedSize: CGSize(width: 1_024, height: 768)
        ),
        captureManager: CameraCaptureManagingStub = CameraCaptureManagingStub(),
        videoFrameListener: @escaping MediaVideoFrameListener = { _ in },
        errorListener: @escaping XmaxErrorListener = { _ in }
    ) -> CameraController {
        CameraController(
            rtcManager: rtcManager,
            permissionManager: permissionManager,
            mediaService: mediaService,
            captureManager: captureManager,
            videoFrameListener: videoFrameListener,
            errorListener: errorListener
        )
    }
}

private final class CameraFrameRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [VideoFrame] = []

    var frames: [VideoFrame] {
        lock.withLock { values }
    }

    func append(_ frame: VideoFrame) {
        lock.withLock {
            values.append(frame)
        }
    }
}
