//
//  RealtimeTiming.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import Foundation

/// A public generation request's deadline and startup timeline, inherited by its worker tasks.
final class RealtimeStartup: @unchecked Sendable {
    @TaskLocal static var current: RealtimeStartup?

    private let attempt: RealtimeTiming.Attempt
    private let timeoutNanoseconds: UInt64
    private let lock = NSLock()
    private var armed = true
    private var failure: XmaxError?

    init(timing: RealtimeTiming = RealtimeTiming(), timeoutNanoseconds: UInt64 = 30_000_000_000) {
        attempt = timing.makeAttempt()
        self.timeoutNanoseconds = timeoutNanoseconds
    }

    var remainingNanoseconds: UInt64 {
        let elapsed = attempt.elapsedNanoseconds
        return elapsed < timeoutNanoseconds ? timeoutNanoseconds - elapsed : 0
    }

    var requestTimeout: TimeInterval? {
        lock.withLock {
            guard armed else { return nil }
            return max(Double(remainingNanoseconds) / 1_000_000_000, 0.001)
        }
    }

    var timeoutError: XmaxError? {
        lock.withLock { failure }
    }

    func recordStage(_ stage: RealtimeTiming.Stage?) {
        attempt.recordStage(stage)
    }

    func markConditionUpdate() {
        attempt.markConditionUpdate()
    }

    /// Freezes the timeline and disarms the deadline at the same point.
    func confirmFirstFrame() throws {
        try lock.withLock {
            if let failure { throw failure }
            attempt.stop()
            armed = false
        }
    }

    func disarm() {
        lock.withLock { armed = false }
    }

    /// Claims the timeout before cancelling the worker, preserving its stage for the caller and log.
    func expire() -> XmaxError? {
        lock.withLock {
            guard armed else { return nil }
            armed = false
            let error = attempt.timeout()
            failure = error
            return error
        }
    }

    func report(error: (any Error)? = nil) {
        attempt.report(error: error)
    }
}

/// Creates independent startup timelines with a shared monotonic clock and log output.
struct RealtimeTiming: Sendable {
    private let clock: @Sendable () -> UInt64
    private let log: @Sendable (String) -> Void

    init(
        clock: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
        log: @escaping @Sendable (String) -> Void = {
            XmaxLogger.timing.info(message: $0, option: .performance)
        }
    ) {
        self.clock = clock
        self.log = log
    }

    func makeAttempt() -> Attempt {
        Attempt(clock: clock, log: log)
    }

    /// The stages shared with Android's startup logs.
    enum Stage: CaseIterable, Sendable {
        case previousCleanup
        case sessionCreation
        case rtcInitialization
        case localStreamPreparation
        case roomJoin
        case publication
        case startSignalSubmission
        case remoteStreamWait
        case firstFrame

        private var descriptions: (chinese: String, english: String, action: String) {
            switch self {
            case .previousCleanup: ("等待上一轮清理", "Previous Request Cleanup", "waiting for the previous request to finish cleanup")
            case .sessionCreation: ("创建会话", "Session Creation", "creating the session")
            case .rtcInitialization: ("初始化 RTC", "RTC Initialization", "initializing RTC")
            case .localStreamPreparation: ("准备本地流", "Local Stream Preparation", "preparing the local stream")
            case .roomJoin: ("RTC 入房", "RTC Room Join", "joining the RTC room")
            case .publication: ("发布本地流", "Local Stream Publication", "publishing the local stream")
            case .startSignalSubmission: ("提交开始信令", "Start Signal Submission", "submitting the start command")
            case .remoteStreamWait: ("等待远端流", "Remote Stream Wait", "waiting for the remote stream")
            case .firstFrame: ("等待首帧", "First Frame Wait", "waiting for the first frame")
            }
        }

        var label: String {
            XmaxLogger.localized(descriptions.chinese, descriptions.english)
        }

        var timeoutMessage: String {
            "Realtime generation startup timed out while \(descriptions.action)."
        }
    }

    /// Collects stages in first-visit order and sums time spent in stages that are revisited.
    final class Attempt: @unchecked Sendable {
        private let lock = NSLock()
        private let clock: @Sendable () -> UInt64
        private let log: @Sendable (String) -> Void
        private let startedAt: UInt64
        private var durations: [(stage: Stage, nanoseconds: UInt64)] = []
        private var activeStage: Stage?
        private var stageStartedAt: UInt64
        private var stoppedAt: UInt64?
        private var isConditionUpdate = false
        private var reported = false

        fileprivate init(clock: @escaping @Sendable () -> UInt64, log: @escaping @Sendable (String) -> Void) {
            self.clock = clock
            self.log = log
            let now = clock()
            startedAt = now
            stageStartedAt = now
        }

        var elapsedNanoseconds: UInt64 {
            Self.interval(from: startedAt, to: clock())
        }

        func recordStage(_ stage: Stage?) {
            lock.withLock {
                guard stoppedAt == nil, !isConditionUpdate, activeStage != stage else { return }
                let now = clock()
                accumulate(until: now)
                activeStage = stage
                stageStartedAt = now
            }
        }

        func markConditionUpdate() {
            lock.withLock {
                if stoppedAt == nil { isConditionUpdate = true }
            }
        }

        func stop() {
            lock.withLock { _ = freeze() }
        }

        func timeout() -> XmaxError {
            lock.withLock {
                if isConditionUpdate {
                    return XmaxError(
                        code: .timeout,
                        message: "Realtime generation timed out while updating the generation conditions."
                    )
                }

                let stage = activeStage ?? .localStreamPreparation
                if stoppedAt == nil { activeStage = stage }
                _ = freeze()
                return XmaxError(code: .timeout, message: stage.timeoutMessage)
            }
        }

        func report(error: (any Error)? = nil) {
            let message = lock.withLock { () -> String? in
                guard !reported, !isConditionUpdate else { return nil }
                reported = true
                let finishedAt = freeze()
                if let error, XmaxError.isCancellation(error) { return nil }
                return format(finishedAt: finishedAt, error: error)
            }
            if let message { log(message) }
        }

        /// Finalizes the active stage once. Requires the timeline lock.
        private func freeze() -> UInt64 {
            if let stoppedAt { return stoppedAt }
            let now = clock()
            accumulate(until: now)
            stoppedAt = now
            return now
        }

        private func accumulate(until now: UInt64) {
            guard let activeStage else { return }
            let elapsed = Self.interval(from: stageStartedAt, to: now)
            if let index = durations.firstIndex(where: { $0.stage == activeStage }) {
                durations[index].nanoseconds += elapsed
            } else {
                durations.append((activeStage, elapsed))
            }
        }

        private func format(finishedAt: UInt64, error: (any Error)?) -> String {
            let title = error == nil
                ? XmaxLogger.localized("实时生成启动耗时", "Realtime Generation Startup Timing")
                : XmaxLogger.localized("实时生成启动未完成耗时", "Incomplete Realtime Generation Startup Timing")
            let separator = XmaxLogger.localized("：", ": ")
            let total = error == nil ? XmaxLogger.localized("总耗时", "Total") : XmaxLogger.localized("已耗时", "Elapsed")
            var details = [total + separator + Self.milliseconds(Self.interval(from: startedAt, to: finishedAt))]

            if error != nil, let activeStage {
                details.append(XmaxLogger.localized("停留阶段", "Pending Stage") + separator + activeStage.label)
            }
            for duration in durations {
                details.append(duration.stage.label + separator + Self.milliseconds(duration.nanoseconds))
            }
            if let error {
                let reason: String
                if let xmaxError = error as? XmaxError, xmaxError.code == .timeout {
                    reason = xmaxError.message
                } else {
                    reason = ErrorMessageFormatter.format(error)
                }
                details.append(XmaxLogger.localized("失败原因", "Failure Reason") + separator + reason)
            }

            return ([title] + details.enumerated().map { index, line in
                (index == details.count - 1 ? "└─ " : "├─ ") + line
            }).joined(separator: "\n")
        }

        private static func interval(from start: UInt64, to end: UInt64) -> UInt64 {
            end >= start ? end - start : 0
        }

        private static func milliseconds(_ nanoseconds: UInt64) -> String {
            String(
                format: "%.1f ms",
                locale: Locale(identifier: "en_US_POSIX"),
                Double(nanoseconds) / 1_000_000
            )
        }
    }
}
