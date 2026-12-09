//
//  MediaPlaybackTimelineTests.swift
//  XmaxSDK
//  Repo: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/WengYuehTing
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import XCTest
@_spi(RTCAdapter) @testable import XmaxSDK

final class MediaPlaybackTimelineTests: XCTestCase {
    func testAudioAndVideoOffsetsUseSameTimelineTimestamp() {
        let timeline = MediaPlaybackTimeline(mediaDurationSeconds: 2)

        let videoTarget = timeline.target(
            loopIndex: 1,
            mediaOffsetSeconds: 0.25
        )
        let audioTarget = timeline.target(
            loopIndex: 1,
            sampleOffset: AudioFrame.sampleRate / 4
        )

        XCTAssertEqual(videoTarget, audioTarget)
        XCTAssertEqual(
            Int64(videoTarget / 1_000),
            Int64(audioTarget / 1_000)
        )
    }

    func testTimelineTimestampAdvancesAcrossPlaybackLoops() {
        let timeline = MediaPlaybackTimeline(mediaDurationSeconds: 2)

        let firstLoopTimestamp = Int64(
            timeline.target(loopIndex: 0, mediaOffsetSeconds: 0) / 1_000
        )
        let secondLoopTimestamp = Int64(
            timeline.target(loopIndex: 1, mediaOffsetSeconds: 0) / 1_000
        )

        XCTAssertGreaterThan(secondLoopTimestamp, firstLoopTimestamp)
        XCTAssertEqual(
            secondLoopTimestamp - firstLoopTimestamp,
            Int64(timeline.cycleDurationNanoseconds / 1_000)
        )
    }

    func testVideoSamplerCapsFastFilesAndPreservesSlowerCadence() {
        let cycleEnd: UInt64 = 1_000_000_000
        for sourceRate in [15, 24, 25, 30, 31, 40, 50, 60, 120] {
            var sampler = VideoFrameSampler(maximumFrameRate: 30)
            let sourceTargets = (0..<sourceRate).map { UInt64($0) * cycleEnd / UInt64(sourceRate) }
            let targets = sourceTargets.compactMap { sourceTarget -> UInt64? in
                guard let target = sampler.target(for: sourceTarget, before: cycleEnd) else { return nil }
                sampler.recordDelivery(at: target)
                return target
            }

            XCTAssertEqual(targets.count, min(sourceRate, 30), "Source rate: \(sourceRate)")
            XCTAssertEqual(targets.first, 0)
            for (first, second) in zip(targets, targets.dropFirst()) {
                XCTAssertGreaterThanOrEqual(second - first, sampler.frameIntervalNanoseconds)
            }
            if sourceRate <= 30 {
                for (source, scheduled) in zip(sourceTargets, targets) {
                    XCTAssertGreaterThanOrEqual(scheduled, source)
                    XCTAssertLessThanOrEqual(scheduled, source + 1_000)
                }
            } else {
                XCTAssertEqual(targets.last, 29 * sampler.frameIntervalNanoseconds)
            }
        }
    }

    func testVideoSamplerMaintainsSpacingAcrossShortLoops() throws {
        var sampler = VideoFrameSampler(maximumFrameRate: 30)
        let first = try XCTUnwrap(sampler.target(for: 0, before: 20_000_000))
        sampler.recordDelivery(at: first)
        let second = try XCTUnwrap(sampler.target(for: 20_000_000, before: 40_000_000))
        XCTAssertEqual(second, sampler.frameIntervalNanoseconds)
        sampler.recordDelivery(at: second)

        XCTAssertNil(sampler.target(for: 40_000_000, before: 60_000_000))
        XCTAssertEqual(sampler.target(for: 60_000_000, before: 80_000_000), 2 * sampler.frameIntervalNanoseconds)
    }
}
