//
//  RealtimeModelTests.swift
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

final class RealtimeModelTests: XCTestCase {
    func testAvailableModels() {
        XCTAssertEqual(RealtimeModel.allCases, [.x2_1, .x2_1_flash, .x2_2, .x2_2_flash])
        XCTAssertNil(RealtimeModel(rawValue: "x2.0"))
        XCTAssertNil(RealtimeModel(rawValue: "x2.1.1-preview-cn"))
        XCTAssertNil(RealtimeModel(rawValue: "x2.1.1-preview-us"))
        XCTAssertNil(RealtimeModel(rawValue: "x2.2-preview"))
        XCTAssertNil(RealtimeModel(rawValue: "x2.2-preview-1209"))
    }

    func testX21AndX22ModelCameraFormats() throws {
        XCTAssertEqual(RealtimeModel.x2_1.displayName, "X2.1")
        XCTAssertEqual(RealtimeModel.x2_2.displayName, "X2.2")
        let expected = [
            RealtimeVideoFormat(width: 1920, height: 1080, fps: 30),
            RealtimeVideoFormat(width: 1080, height: 1920, fps: 30),
            RealtimeVideoFormat(width: 1408, height: 1408, fps: 30),
            RealtimeVideoFormat(width: 1152, height: 1536, fps: 30),
            RealtimeVideoFormat(width: 1536, height: 1152, fps: 30)
        ]
        for model in [RealtimeModel.x2_1, .x2_2] {
            XCTAssertEqual(model.defaultFrameRate, 30)
            XCTAssertEqual(model.minimumInputPixels, 200_000)
            XCTAssertEqual(model.maximumInputPixels, 2_100_000)
            XCTAssertEqual(model.inputSizeAlignment, 32)
            XCTAssertEqual(model.defaultCameraVideoFormat, expected[1])
            XCTAssertEqual(model.supportedVideoFormats, expected)
            XCTAssertEqual(try RealtimeCameraRatio.allCases.map(model.resolveCameraFormat), expected)
        }
    }

    func testFlashModelCameraFormats() throws {
        XCTAssertEqual(RealtimeModel.x2_1_flash.displayName, "X2.1 Flash")
        XCTAssertEqual(RealtimeModel.x2_2_flash.displayName, "X2.2 Flash")
        let expectedFormats = [
            RealtimeVideoFormat(width: 704, height: 1280, fps: 30),
            RealtimeVideoFormat(width: 1280, height: 704, fps: 30),
            RealtimeVideoFormat(width: 960, height: 960, fps: 30),
            RealtimeVideoFormat(width: 1024, height: 768, fps: 30),
            RealtimeVideoFormat(width: 768, height: 1024, fps: 30)
        ]
        let expectedRatios = [
            expectedFormats[1],
            expectedFormats[0],
            expectedFormats[2],
            expectedFormats[4],
            expectedFormats[3]
        ]
        for model in [RealtimeModel.x2_1_flash, .x2_2_flash] {
            XCTAssertEqual(model.defaultFrameRate, 30)
            XCTAssertEqual(model.minimumInputPixels, 200_000)
            XCTAssertEqual(model.maximumInputPixels, 921_600)
            XCTAssertEqual(model.inputSizeAlignment, 32)
            XCTAssertEqual(model.defaultCameraVideoFormat, expectedFormats[0])
            XCTAssertEqual(model.supportedVideoFormats, expectedFormats)
            XCTAssertEqual(try RealtimeCameraRatio.allCases.map(model.resolveCameraFormat), expectedRatios)
        }
    }

    func testContextNormalizesPromptAndReferencePath() {
        XCTAssertEqual(
            RealtimeContext(
                prompt: "  animate this  ",
                referencePath: "  /image.png  "
            ),
            RealtimeContext(
                prompt: "animate this",
                referencePath: "/image.png"
            )
        )
        XCTAssertNil(
            RealtimeContext(prompt: "prompt", referencePath: " \n ")
                .referencePath
        )
    }

    func testVideoFormatRequiresPositiveEvenDimensions() throws {
        XCTAssertNoThrow(
            try RealtimeVideoFormat(width: 720, height: 1280, fps: 30)
                .validate()
        )

        XCTAssertThrowsError(
            try RealtimeVideoFormat(width: 721, height: 1280, fps: 30)
                .validate()
        ) { error in
            XCTAssertEqual((error as? XmaxError)?.code, .invalidConfiguration)
        }
        XCTAssertThrowsError(
            try RealtimeVideoFormat(width: 720, height: 1280, fps: 0)
                .validate()
        ) { error in
            XCTAssertEqual((error as? XmaxError)?.code, .invalidConfiguration)
        }
    }

    func testVideoTrackUpdatesReadableMetadata() {
        let emptyTrack = RealtimeVideoTrack(id: "empty-track")
        let track = RealtimeVideoTrack(
            id: "track-1",
            videoFormat: RealtimeVideoFormat(
                width: 720,
                height: 1280,
                fps: 30
            ),
            position: .front
        )

        track.updateVideoFormat(
            RealtimeVideoFormat(
                width: 1080,
                height: 1920,
                fps: 24
            )
        )
        track.updatePosition(.back)

        XCTAssertEqual(track.id, "track-1")
        XCTAssertEqual(
            track.videoFormat,
            RealtimeVideoFormat(width: 1080, height: 1920, fps: 24)
        )
        XCTAssertEqual(track.position, .back)
        XCTAssertNil(emptyTrack.videoFormat)
        XCTAssertNil(emptyTrack.position)
    }

    func testRealtimeEnumRawValuesMatchCrossPlatformContract() {
        XCTAssertEqual(RealtimeModel.x2_1.rawValue, "x2.1")
        XCTAssertEqual(RealtimeConnectionState.generating.rawValue, "Generating")
        XCTAssertEqual(RealtimeNetworkQualityLevel.veryBad.rawValue, "VeryBad")
        XCTAssertEqual(RealtimePerformanceStatus.recovered.rawValue, "Recovered")
    }
}
