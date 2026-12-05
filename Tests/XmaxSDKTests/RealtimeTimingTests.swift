//
//  RealtimeTimingTests.swift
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

final class RealtimeTimingTests: XCTestCase {
    override func tearDown() {
        XmaxLogger.configure(options: [])
        super.tearDown()
    }

    func testStartupSumsNineVisitedStagesAndStopsAtTheFirstFrame() throws {
        XmaxLogger.configure(options: [], language: .chinese)
        let recorder = RealtimeTimingTestRecorder()
        let startup = RealtimeStartup(timing: recorder.timing)
        let phases: [(RealtimeTiming.Stage, UInt64)] = [
            (.previousCleanup, 2), (.localStreamPreparation, 3), (.sessionCreation, 10),
            (.rtcInitialization, 1), (.localStreamPreparation, 2), (.roomJoin, 8), (.publication, 4),
            (.startSignalSubmission, 3), (.remoteStreamWait, 7), (.firstFrame, 60)
        ]
        for (stage, elapsed) in phases {
            startup.recordStage(stage)
            recorder.advance(milliseconds: elapsed)
        }

        try startup.confirmFirstFrame()
        recorder.advance(milliseconds: 100)
        startup.report()
        startup.report()
        XCTAssertNil(startup.expire())
        XCTAssertEqual(recorder.logs, ["""
        实时生成启动耗时
        ├─ 总耗时：100.0 ms
        ├─ 等待上一轮清理：2.0 ms
        ├─ 准备本地流：5.0 ms
        ├─ 创建会话：10.0 ms
        ├─ 初始化 RTC：1.0 ms
        ├─ RTC 入房：8.0 ms
        ├─ 发布本地流：4.0 ms
        ├─ 提交开始信令：3.0 ms
        ├─ 等待远端流：7.0 ms
        └─ 等待首帧：60.0 ms
        """])
    }

    func testOverlappingAttemptsKeepTheirOwnStages() {
        XmaxLogger.configure(options: [], language: .english)
        let recorder = RealtimeTimingTestRecorder()
        let first = recorder.timing.makeAttempt()
        first.recordStage(.sessionCreation)
        recorder.advance(milliseconds: 5)

        let reused = recorder.timing.makeAttempt()
        reused.recordStage(.startSignalSubmission)
        recorder.advance(milliseconds: 2)
        reused.recordStage(.firstFrame)
        recorder.advance(milliseconds: 11)
        reused.stop()
        reused.report()
        first.report(error: XmaxError(code: .rtcError, message: "session failed"))

        XCTAssertEqual(recorder.logs.first, """
        Realtime Generation Startup Timing
        ├─ Total: 13.0 ms
        ├─ Start Signal Submission: 2.0 ms
        └─ First Frame Wait: 11.0 ms
        """)
        XCTAssertTrue(recorder.logs.last?.contains("Pending Stage: Session Creation") == true)
        XCTAssertTrue(recorder.logs.last?.contains("Session Creation: 18.0 ms") == true)
        XCTAssertFalse(recorder.logs.last?.contains("Start Signal Submission") == true)
    }

    func testTimeoutFreezesThePendingStageBeforeRollback() throws {
        XmaxLogger.configure(options: [], language: .english)
        let recorder = RealtimeTimingTestRecorder()
        let startup = RealtimeStartup(timing: recorder.timing)
        startup.recordStage(.sessionCreation)
        recorder.advance(milliseconds: 100)
        startup.recordStage(.firstFrame)
        recorder.advance(milliseconds: 29_900)
        let error = try XCTUnwrap(startup.expire())
        recorder.advance(milliseconds: 150)
        startup.recordStage(.roomJoin)
        startup.report(error: error)

        XCTAssertEqual(error.code, .timeout)
        XCTAssertEqual(error.message, "Realtime generation startup timed out while waiting for the first frame.")
        XCTAssertEqual(recorder.logs, ["""
        Incomplete Realtime Generation Startup Timing
        ├─ Elapsed: 30000.0 ms
        ├─ Pending Stage: First Frame Wait
        ├─ Session Creation: 100.0 ms
        ├─ First Frame Wait: 29900.0 ms
        └─ Failure Reason: \(error.message)
        """])
    }

    func testConditionUpdateUsesTheThirtySecondBudgetWithoutATimingLog() throws {
        let recorder = RealtimeTimingTestRecorder()
        let startup = RealtimeStartup(timing: recorder.timing)
        startup.recordStage(.previousCleanup)
        recorder.advance(milliseconds: 200)
        startup.markConditionUpdate()
        XCTAssertEqual(startup.remainingNanoseconds, 29_800_000_000)

        recorder.advance(milliseconds: 29_800)
        XCTAssertEqual(startup.remainingNanoseconds, 0)
        let error = try XCTUnwrap(startup.expire())
        XCTAssertEqual(error, XmaxError(
            code: .timeout,
            message: "Realtime generation timed out while updating the generation conditions."
        ))
        startup.report(error: error)
        XCTAssertTrue(recorder.logs.isEmpty)
    }
}

/// A deterministic clock and log sink for timing tests.
final class RealtimeTimingTestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var now: UInt64 = 0
    private var messages: [String] = []

    var timing: RealtimeTiming {
        RealtimeTiming(
            clock: { self.lock.withLock { self.now } },
            log: { message in self.lock.withLock { self.messages.append(message) } }
        )
    }

    var logs: [String] {
        lock.withLock { messages }
    }

    func advance(milliseconds: UInt64) {
        lock.withLock { now += milliseconds * 1_000_000 }
    }
}
