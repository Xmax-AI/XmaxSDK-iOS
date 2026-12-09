//
//  PCMFramePacketizerTests.swift
//  XmaxSDK
//  Repo: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/WengYuehTing
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import Foundation
import XCTest
@_spi(RTCAdapter) @testable import XmaxSDK

final class PCMFramePacketizerTests: XCTestCase {
    func testContinuousInputRetainsPartialPacketsAndSampleOffsets() {
        var packetizer = PCMFramePacketizer()
        let samples = pcmData(sample: 3, count: 240)
        for index in 0..<1000 {
            packetizer.append(samples, at: index * 240)
            if index.isMultiple(of: 2) {
                XCTAssertNil(packetizer.nextFrame())
            } else {
                let packet = packetizer.nextFrame()
                XCTAssertEqual(packet?.sampleOffset, (index - 1) * 240)
                XCTAssertEqual(packet?.data, samples + samples)
            }
        }
        packetizer.finishWithSilence()
        XCTAssertNil(packetizer.nextFrame())
    }

    func testPacketizesPCMIntoTenMillisecondFrames() {
        let firstFrame = pcmData(sample: 1, count: AudioFrame.samplesPerFrame)
        let secondFrame = pcmData(sample: 2, count: AudioFrame.samplesPerFrame)
        var packetizer = PCMFramePacketizer(
            totalSamples: AudioFrame.samplesPerFrame * 2
        )

        packetizer.append(firstFrame + secondFrame, at: 0)

        XCTAssertEqual(packetizer.nextFrame()?.data, firstFrame)
        XCTAssertEqual(packetizer.nextFrame()?.data, secondFrame)
        XCTAssertNil(packetizer.nextFrame())
    }

    func testFillsTimelineGapsAndTailWithSilence() {
        let samples = pcmData(sample: 7, count: AudioFrame.samplesPerFrame)
        let silence = pcmData(sample: 0, count: AudioFrame.samplesPerFrame)
        var packetizer = PCMFramePacketizer(
            totalSamples: AudioFrame.samplesPerFrame * 3
        )

        packetizer.append(samples, at: AudioFrame.samplesPerFrame)
        packetizer.finishWithSilence()

        XCTAssertEqual(packetizer.nextFrame()?.data, silence)
        XCTAssertEqual(packetizer.nextFrame()?.data, samples)
        XCTAssertEqual(packetizer.nextFrame()?.data, silence)
        XCTAssertNil(packetizer.nextFrame())
    }
}

private extension PCMFramePacketizerTests {
    func pcmData(sample: Int16, count: Int) -> Data {
        var samples = Array(repeating: sample, count: count)
        return samples.withUnsafeMutableBytes { Data($0) }
    }
}
