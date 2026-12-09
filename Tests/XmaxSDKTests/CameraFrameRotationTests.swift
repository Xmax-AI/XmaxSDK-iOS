//
//  CameraFrameRotationTests.swift
//  XmaxSDK
//  Repo: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/WengYuehTing
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import CoreVideo
import Foundation
import XCTest
@_spi(RTCAdapter) @testable import XmaxSDK

final class CameraFrameRotationTests: XCTestCase {
    func testClockwiseCorrectionAndMirrorPreserveNV12ChromaPairs() throws {
        let buffer = try makePortraitBuffer()
        let rotation = RealtimeCameraRotation.rotation90.frameRotation(relativeTo: .rotation0, mirrored: true)
        XCTAssertEqual(rotation, .rotation270)
        let frame = try VideoFrameConverter.convert(
            pixelBuffer: buffer, outputWidth: 4, outputHeight: 2, rotation: rotation, timestampUs: 123
        )
        let mirrored = try VideoFrameConverter.mirrorNV12(frame)

        XCTAssertEqual(mirrored.planes[0].data, Data([8, 6, 4, 2, 7, 5, 3, 1, 102, 202, 101, 201]))
        XCTAssertEqual(mirrored.planes[1].byteOffset, 8)
        XCTAssertEqual(mirrored.format, frame.format)
        XCTAssertEqual(mirrored.timestampUs, frame.timestampUs)
    }

    func testManualRotationKeepsOutputDimensionsAndZeroRestoresAutomaticAngle() throws {
        let buffer = try makePortraitBuffer()
        let automatic = CameraOrientation.landscapeLeft.frameRotation
        let corrected = try VideoFrameConverter.convert(
            pixelBuffer: buffer, outputWidth: 4, outputHeight: 2,
            rotation: RealtimeCameraRotation.rotation90.frameRotation(relativeTo: automatic, mirrored: false),
            timestampUs: 123
        )
        let reset = try VideoFrameConverter.convert(
            pixelBuffer: buffer, outputWidth: 4, outputHeight: 2,
            rotation: RealtimeCameraRotation.rotation0.frameRotation(relativeTo: automatic, mirrored: false),
            timestampUs: 124
        )

        XCTAssertEqual(corrected.format.width, 4)
        XCTAssertEqual(corrected.format.height, 2)
        XCTAssertEqual(corrected.format, reset.format)
        XCTAssertNotEqual(corrected.planes[0].data, reset.planes[0].data)
        XCTAssertEqual(reset.planes[0].data, Data([2, 4, 6, 8, 1, 3, 5, 7, 101, 201, 102, 202]))
    }

    func testFixedPortraitFrameRotatesIntoEachWindowOrientation() throws {
        let buffer = try makePortraitBuffer()
        let cases: [(CameraOrientation, [UInt8], [UInt8])] = [
            (.portrait, [1, 2, 3, 4, 5, 6, 7, 8], [101, 201, 102, 202]),
            (.landscapeLeft, [2, 4, 6, 8, 1, 3, 5, 7], [101, 201, 102, 202]),
            (.portraitUpsideDown, [8, 7, 6, 5, 4, 3, 2, 1], [102, 202, 101, 201]),
            (.landscapeRight, [7, 5, 3, 1, 8, 6, 4, 2], [102, 202, 101, 201])
        ]

        // 重复切换使用同一个采集基准，不对上一帧的方向累加旋转。
        for _ in 0..<3 {
            for (orientation, luma, chroma) in cases {
                let frame = try VideoFrameConverter.convert(
                    pixelBuffer: buffer,
                    outputWidth: orientation.isLandscape ? 4 : 2,
                    outputHeight: orientation.isLandscape ? 2 : 4,
                    rotation: orientation.frameRotation,
                    timestampUs: 123
                )

                XCTAssertEqual(frame.format.width, orientation.isLandscape ? 4 : 2)
                XCTAssertEqual(frame.format.height, orientation.isLandscape ? 2 : 4)
                XCTAssertEqual(frame.planes[0].data, Data(luma + chroma), "\(orientation)")
                XCTAssertEqual(frame.planes[1].byteOffset, 8)
                XCTAssertEqual(frame.planes[1].byteLength, 4)
                XCTAssertEqual(frame.rotation, .rotation0)
                XCTAssertEqual(frame.timestampUs, 123)
            }
        }
    }

    func testRotationPreservesModelBucketDimensions() throws {
        let buffer = try makePortraitBuffer()

        for orientation in [CameraOrientation.portrait, .landscapeLeft, .landscapeRight, .portraitUpsideDown] {
            let frame = try VideoFrameConverter.convert(
                pixelBuffer: buffer,
                outputWidth: orientation.isLandscape ? 1920 : 1024,
                outputHeight: orientation.isLandscape ? 1024 : 1920,
                rotation: orientation.frameRotation,
                timestampUs: 456
            )

            XCTAssertEqual(frame.format.width, orientation.isLandscape ? 1920 : 1024)
            XCTAssertEqual(frame.format.height, orientation.isLandscape ? 1024 : 1920)
            XCTAssertEqual(frame.planes[0].byteLength, 1024 * 1920)
            XCTAssertEqual(frame.planes[1].byteLength, 1024 * 1920 / 2)
            XCTAssertEqual(frame.rotation, .rotation0)
        }
    }

    func testBGRARotationPreservesPixelOrderAndChannels() throws {
        var storage: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 2, 4, kCVPixelFormatType_32BGRA, nil, &storage), kCVReturnSuccess)
        let buffer = try XCTUnwrap(storage)
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for row in 0..<4 {
            for column in 0..<2 {
                let offset = row * stride + column * 4
                base[offset] = UInt8(row * 2 + column + 1)
                base[offset + 1] = 20
                base[offset + 2] = 30
                base[offset + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])

        let cases: [(VideoRotation, [UInt8])] = [
            (.rotation0, [1, 2, 3, 4, 5, 6, 7, 8]),
            (.rotation90, [7, 5, 3, 1, 8, 6, 4, 2]),
            (.rotation180, [8, 7, 6, 5, 4, 3, 2, 1]),
            (.rotation270, [2, 4, 6, 8, 1, 3, 5, 7])
        ]
        for (rotation, expected) in cases {
            let landscape = rotation == .rotation90 || rotation == .rotation270
            let frame = try VideoFrameConverter.convert(
                pixelBuffer: buffer,
                outputWidth: landscape ? 4 : 2,
                outputHeight: landscape ? 2 : 4,
                rotation: rotation,
                timestampUs: 123
            )
            XCTAssertEqual(frame.rotation, .rotation0)
            let data = try XCTUnwrap(frame.planes.first).data
            XCTAssertEqual((0..<8).map { data[$0 * 4] }, expected)
            XCTAssertEqual((0..<8).map { data[$0 * 4 + 3] }, Array(repeating: 255, count: 8))
        }
    }
}

private extension CameraFrameRotationTests {
    func makePortraitBuffer() throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, 2, 4,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            nil, &buffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        let pixelBuffer = try XCTUnwrap(buffer)
        let lockStatus = CVPixelBufferLockBaseAddress(pixelBuffer, [])
        XCTAssertEqual(lockStatus, kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        let luma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0))
            .assumingMemoryBound(to: UInt8.self)
        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        for row in 0..<4 {
            luma[row * lumaStride] = UInt8(row * 2 + 1)
            luma[row * lumaStride + 1] = UInt8(row * 2 + 2)
        }

        let chroma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1))
            .assumingMemoryBound(to: UInt8.self)
        let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)
        for row in 0..<2 {
            chroma[row * chromaStride] = UInt8(101 + row)
            chroma[row * chromaStride + 1] = UInt8(201 + row)
        }

        return pixelBuffer
    }
}
