//
//  VeRtcAudioPacer.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import Foundation

/// Sends external PCM on VeRTC's clock, independently of capture callback cadence.
final class VeRtcAudioPacer: @unchecked Sendable {

    /// The number of samples VeRTC expects per tick at 48 kHz.
    static let samplesPerPacket = 480

    /// The duration of one native submission.
    private static let interval = DispatchTimeInterval.milliseconds(10)

    /// The starting buffer that absorbs jitter in the producer's callbacks.
    private static let minimumBufferedPackets = 2

    /// Bounds pending audio at 120 ms while allowing a full decoder callback to queue.
    private static let maximumBufferedPackets = 12

    /// Drops catch-up ticks too close to a send that was delayed by a busy engine.
    private static let minimumSendIntervalNanoseconds: UInt64 = 5_000_000

    /// The size of one mono PCM16 packet.
    private static let packetBytes = samplesPerPacket * MemoryLayout<Int16>.size

    /// The two milliseconds blended across a PCM gap or packet discard.
    private static let seamSamples = 96

    /// Keeps the native input clock running during a temporary PCM underrun.
    private static let silence = Data(count: packetBytes)

    /// Orders audio submissions with native publication and teardown.
    private let engineLock: NSLock

    /// Runs pacing independently of UI and decoder callbacks.
    private let worker = DispatchQueue(label: "ai.xmax.sdk.vertc.audio", qos: .userInitiated)

    /// Pushes one PCM packet while holding the same lock as publication changes.
    private let send: @Sendable (Data) -> Void

    /// The timer for the current audio publication.
    private var timer: (any DispatchSourceTimer)?

    /// Rejects callbacks that were already scheduled when their publication stopped.
    private var publicationID: UUID?

    /// The most recent native send on the timer's monotonic clock.
    private var lastSendAt: UInt64?

    /// The newest pending packets in decode order.
    private var pending: [Data] = []

    /// Whether enough PCM has arrived to start or resume sending real samples.
    private var primed = false

    /// Connects a discontinuity to the final sample of the previous native submission.
    private var lastSample: Int16 = 0

    /// Marks the next voiced packet after starting, underrunning, or discarding PCM.
    private var needsSeam = true

    /// Uses the supplied lock for native sends and caller-side queue operations.
    init(
        engineLock: NSLock,
        send: @escaping @Sendable (Data) -> Void
    ) {
        self.engineLock = engineLock
        self.send = send
        pending.reserveCapacity(Self.maximumBufferedPackets)
    }

    /// Cancels the timer when its owner is released.
    deinit {
        timer?.cancel()
    }

    /// Starts one publication while the caller holds the engine lock.
    func start() {
        guard timer == nil else { return }

        let id = UUID()
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: worker)
        timer.schedule(
            deadline: .now() + Self.interval,
            repeating: Self.interval,
            leeway: .milliseconds(1)
        )
        timer.setEventHandler { [weak self] in self?.sendNextPacket(for: id) }
        publicationID = id
        self.timer = timer
        timer.activate()
    }

    /// Discards pending audio and invalidates callbacks while the caller holds the engine lock.
    func stop() {
        publicationID = nil
        timer?.cancel()
        timer = nil
        lastSendAt = nil
        pending.removeAll(keepingCapacity: true)
        primed = false
        lastSample = 0
        needsSeam = true
    }

    /// Queues a complete PCM packet while the caller holds the engine lock.
    func enqueue(
        _ packet: Data
    ) {
        guard publicationID != nil, packet.count == Self.packetBytes else { return }
        if pending.count == Self.maximumBufferedPackets {
            pending.removeFirst()
            needsSeam = true
        }
        pending.append(packet)
    }

    /// Sends at most one packet per callback, including when the timer coalesces missed ticks.
    private func sendNextPacket(
        for id: UUID
    ) {
        engineLock.withLock {
            guard publicationID == id else { return }
            let now = DispatchTime.now().uptimeNanoseconds
            if let lastSendAt, now - lastSendAt < Self.minimumSendIntervalNanoseconds { return }
            lastSendAt = now

            send(nextPacket())
        }
    }

    /// Preserves continuous PCM and smooths the boundary when adding silence or skipping data.
    private func nextPacket() -> Data {
        if pending.isEmpty { primed = false }
        if pending.count >= Self.minimumBufferedPackets { primed = true }
        let packet = primed ? pending.removeFirst() : Self.silence
        let blend = primed ? needsSeam : lastSample != 0
        let output = blend ? Self.smoothPrefix(of: packet, from: lastSample) : packet
        lastSample = primed ? packet.withUnsafeBytes {
            Int16(littleEndian: $0.loadUnaligned(fromByteOffset: Self.packetBytes - 2, as: Int16.self))
        } : 0
        needsSeam = !primed
        return output
    }

    /// Blends a packet from the previous sample without changing its timing or remaining samples.
    private static func smoothPrefix(
        of packet: Data,
        from previous: Int16
    ) -> Data {
        var output = packet
        let lastBlendSample = Int32(seamSamples - 1)
        output.withUnsafeMutableBytes { bytes in
            for index in 0..<seamSamples {
                let offset = index * MemoryLayout<Int16>.size
                let sample = Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self))
                let step = Int32(index)
                let value = (Int32(previous) * (lastBlendSample - step) + Int32(sample) * step) / lastBlendSample
                bytes[offset] = UInt8(truncatingIfNeeded: value)
                bytes[offset + 1] = UInt8(truncatingIfNeeded: value >> 8)
            }
        }
        return output
    }
}
