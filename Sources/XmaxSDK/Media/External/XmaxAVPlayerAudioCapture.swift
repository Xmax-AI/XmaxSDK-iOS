//
//  XmaxAVPlayerAudioCapture.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import AVFoundation
import CoreMedia
import MediaToolbox

/// Supplies the audio of an existing AVPlayer item to an external realtime source.
///
/// Install the audio mix before playback or preroll. The mix passes through the player's
/// original audio and captures PCM independently of the player's listening volume.
public final class XmaxAVPlayerAudioCapture: @unchecked Sendable {

    /// An owned PCM buffer and its pending position on the item's timeline.
    private struct CapturedAudio {

        /// The buffer with its first sample timestamped in media time.
        let samples: CMSampleBuffer

        /// The nominal number of frames per second.
        let sampleRate: CMTimeScale

        /// The capture segment after the most recent discontinuity.
        let segment: UInt64

        /// The number of samples already removed for delivery.
        var offset = 0

        /// The presentation time of the next sample on the item clock.
        var mediaTime: CMTime {
            samples.presentationTimeStamp + CMTime(value: Int64(offset), timescale: sampleRate)
        }

        /// The number of samples still waiting in this buffer.
        var remainingFrames: Int { samples.numSamples - offset }
    }

    /// The destination and timing state, accessed only by the delivery queue.
    private final class Binding {

        /// The sink for the current source.
        let sink: any RealtimeExternalFrameSink

        /// The current item's playback clock.
        let timebase: CMTimebase

        /// The most recent segment delivered to the sink.
        var segment: UInt64?

        /// The expected start of the next contiguous piece in media time.
        var nextMediaTime = CMTime.invalid

        /// The end of the last submitted piece on the host clock.
        var nextHostTime = CMTime.zero

        /// The format of the reusable PCM buffer.
        var scratchFormat: CMAudioFormatDescription?

        /// The reusable buffer for reading a portion of the captured PCM.
        var scratch: AVAudioPCMBuffer?

        /// Receives PCM for the given playback item.
        init(
            sink: any RealtimeExternalFrameSink,
            timebase: CMTimebase,
        ) {
            self.sink = sink
            self.timebase = timebase
        }
    }

    /// Bounds the amount of audio decoded ahead of playback.
    private static let maximumPendingBuffers = 64

    /// Allows a 10 ms head start when delivering a PCM piece to the sink.
    private static let playbackLead = CMTime(value: 1, timescale: 100)

    /// Discards audio that missed its playback time by more than 100 ms.
    private static let maximumLateness = CMTime(value: 1, timescale: 10)

    /// Protects the handoff from the render thread to the delivery queue.
    private let inputLock = NSLock()

    /// Whether the tap should collect audio for an attached sink.
    private var collecting = false

    /// The buffers waiting to reach their playback position.
    private var pending: [CapturedAudio] = []

    /// The end of the last captured PCM on the item clock.
    private var captureEnd = CMTime.invalid

    /// Identifies the current continuous PCM segment.
    private var captureSegment: UInt64 = 0

    /// The negotiated audio format, accessed only by the tap callbacks.
    private var format: (description: CMAudioFormatDescription, sampleRate: CMTimeScale)?

    /// Keeps conversion and SDK calls off the audio render thread.
    private let deliveryQueue = DispatchQueue(label: "ai.xmax.sdk.avplayer.audio", qos: .userInitiated)

    /// The active sink and its playback timeline.
    private var binding: Binding?

    /// Polls the player's position while a sink is attached.
    private var timer: (any DispatchSourceTimer)?

    /// Creates a capture tap for one AVPlayer item.
    public init() {}

    /// Cancels delivery if the tap and receiver are released.
    deinit {
        timer?.cancel()
    }

    /// Creates a pass-through mix that reads the original PCM from the specified track.
    ///
    /// - Parameter track: The audio track played by the item.
    /// - Returns: The mix to install on the item before playback.
    /// - Throws: An error if the system cannot create the tap.
    public func mix(
        for track: AVAssetTrack,
    ) throws -> AVAudioMix {
        let context = Unmanaged.passRetained(self)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: context.toOpaque(),
            init: { _, info, storage in storage.pointee = info },
            finalize: { tap in
                Unmanaged<XmaxAVPlayerAudioCapture>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, format in XmaxAVPlayerAudioCapture.capture(tap).prepare(format.pointee) },
            unprepare: { tap in XmaxAVPlayerAudioCapture.capture(tap).format = nil },
            process: { tap, frames, _, buffers, produced, flags in
                var range = CMTimeRange.invalid
                let status = MTAudioProcessingTapGetSourceAudio(
                    tap,
                    frames,
                    buffers,
                    flags,
                    &range,
                    produced,
                )
                guard status == noErr else {
                    produced.pointee = 0
                    return
                }
                XmaxAVPlayerAudioCapture.capture(tap).enqueue(
                    buffers,
                    frames: produced.pointee,
                    mediaTime: range.start,
                    startsSegment: flags.pointee & kMTAudioProcessingTapFlag_StartOfStream != 0,
                )
            },
        )
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PreEffects,
            &tap,
        )
        guard status == noErr, let tap else {
            context.release()
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return mix
    }

    /// Starts forwarding audio against the playback clock of the item that owns the tap.
    ///
    /// - Parameters:
    ///   - sink: The SDK receiver for the currently bound external source.
    ///   - timebase: The item's timebase, synchronized with the source's video output.
    @MainActor
    public func bind(
        to sink: any RealtimeExternalFrameSink,
        timebase: CMTimebase,
    ) {
        deliveryQueue.sync { installBinding(sink: sink, timebase: timebase) }
    }

    /// Stops delivery, discards pending PCM, and waits for any in-flight sink call.
    @MainActor
    public func unbind() {
        deliveryQueue.sync { clearBinding() }
    }

    /// Installs the receiver and its nonisolated timer on the delivery queue.
    private func installBinding(
        sink: any RealtimeExternalFrameSink,
        timebase: CMTimebase,
    ) {
        clearBinding()
        binding = Binding(sink: sink, timebase: timebase)
        inputLock.withLock { collecting = true }
        let timer = DispatchSource.makeTimerSource(queue: deliveryQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(5), leeway: .milliseconds(1))
        timer.setEventHandler(handler: { @Sendable [weak self] in self?.deliverDueAudio() })
        self.timer = timer
        timer.activate()
    }

    /// Releases the current sink and its queued buffers on the delivery queue.
    private func clearBinding() {
        timer?.cancel()
        timer = nil
        binding = nil
        inputLock.withLock {
            collecting = false
            pending.removeAll(keepingCapacity: true)
            captureEnd = .invalid
        }
    }

    /// Retrieves the object retained for the tap's lifetime.
    private static func capture(
        _ tap: MTAudioProcessingTap,
    ) -> XmaxAVPlayerAudioCapture {
        Unmanaged<XmaxAVPlayerAudioCapture>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    }

    /// Stores the format negotiated by the player before it supplies PCM.
    private func prepare(
        _ description: AudioStreamBasicDescription,
    ) {
        var description = description
        var format: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &description,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &format,
        )
        if status == noErr, let format, let rate = CMTimeScale(exactly: description.mSampleRate), rate > 0 {
            self.format = (format, rate)
        } else {
            self.format = nil
        }
    }

    /// Copies source samples before the audio renderer reuses them.
    private func enqueue(
        _ buffers: UnsafeMutablePointer<AudioBufferList>,
        frames: CMItemCount,
        mediaTime: CMTime,
        startsSegment: Bool,
    ) {
        guard let format, inputLock.try() else { return }
        defer { inputLock.unlock() }
        guard collecting else { return }

        let tolerance = CMTime(value: 1, timescale: format.sampleRate)
        let jumps = mediaTime.isNumeric && captureEnd.isNumeric
            && CMTimeAbsoluteValue(mediaTime - captureEnd) > tolerance
        if startsSegment || jumps {
            captureSegment &+= 1
            pending.removeAll(keepingCapacity: true)
            captureEnd = .invalid
        }
        let start = captureEnd.isNumeric ? captureEnd : mediaTime
        guard frames > 0, start.isNumeric,
            let sample = Self.copyPCM(buffers, frames: frames, format: format.description, timestamp: start)
        else { return }
        if pending.count == Self.maximumPendingBuffers { pending.removeFirst() }
        pending.append(CapturedAudio(samples: sample, sampleRate: format.sampleRate, segment: captureSegment))
        captureEnd = start + CMTime(value: Int64(frames), timescale: format.sampleRate)
    }

    /// Submits PCM when its media timestamp reaches the item's playback position.
    private func deliverDueAudio() {
        guard let binding, CMTimebaseGetEffectiveRate(binding.timebase) > 0, binding.sink.isRequestingFrames else {
            return
        }
        let position = CMTimebaseGetTime(binding.timebase)
        guard position.isNumeric else { return }

        while let (audio, frames) = takeAudio(through: position + Self.playbackLead) {
            let mediaTime = audio.mediaTime
            guard position - mediaTime <= Self.maximumLateness else { continue }
            let joinsPrevious = audio.segment == binding.segment && mediaTime == binding.nextMediaTime
            let timestamp: CMTime
            if joinsPrevious {
                timestamp = binding.nextHostTime
            } else {
                let projected = CMSyncConvertTime(mediaTime, from: binding.timebase, to: CMClockGetHostTimeClock())
                guard projected.isNumeric, projected >= .zero else { continue }
                timestamp = max(projected, binding.nextHostTime)
            }
            guard let sample = makeDeliveryBuffer(audio, frames: frames, timestamp: timestamp, binding: binding),
                inputLock.withLock({ audio.segment == captureSegment })
            else { continue }
            binding.segment = audio.segment
            let duration = CMTime(value: Int64(frames), timescale: audio.sampleRate)
            binding.nextMediaTime = mediaTime + duration
            binding.nextHostTime = timestamp + duration
            binding.sink.pushAudio(sample)
        }
    }

    /// Removes at most 10 ms of eligible source PCM to avoid sending a decoder burst early.
    private func takeAudio(
        through position: CMTime,
    ) -> (CapturedAudio, Int)? {
        inputLock.withLock {
            guard let audio = pending.first, audio.mediaTime <= position else { return nil }
            let frames = min(audio.remainingFrames, max(1, Int(audio.sampleRate) / 100))
            if frames == audio.remainingFrames {
                pending.removeFirst()
            } else {
                pending[0].offset += frames
            }
            return (audio, frames)
        }
    }

    /// Creates a host-timestamped PCM piece, including for noninterleaved decoder output.
    private func makeDeliveryBuffer(
        _ audio: CapturedAudio,
        frames: Int,
        timestamp: CMTime,
        binding: Binding,
    ) -> CMSampleBuffer? {
        guard let format = audio.samples.formatDescription else { return nil }
        if binding.scratchFormat != format {
            binding.scratch = AVAudioPCMBuffer(
                pcmFormat: AVAudioFormat(cmAudioFormatDescription: format),
                frameCapacity: AVAudioFrameCount(max(1, Int(audio.sampleRate) / 100)),
            )
            binding.scratchFormat = format
        }
        guard let scratch = binding.scratch else { return nil }
        scratch.frameLength = AVAudioFrameCount(frames)
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            audio.samples,
            at: Int32(audio.offset),
            frameCount: Int32(frames),
            into: scratch.mutableAudioBufferList,
        )
        guard status == noErr else { return nil }
        return Self.copyPCM(scratch.audioBufferList, frames: frames, format: format, timestamp: timestamp)
    }

    /// Copies an audio buffer list into an owned, ready PCM sample buffer.
    private static func copyPCM(
        _ buffers: UnsafePointer<AudioBufferList>,
        frames: CMItemCount,
        format: CMAudioFormatDescription,
        timestamp: CMTime,
    ) -> CMSampleBuffer? {
        var sample: CMSampleBuffer?
        let status = CMAudioSampleBufferCreateWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: nil,
            dataReady: false,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: format,
            sampleCount: frames,
            presentationTimeStamp: timestamp,
            packetDescriptions: nil,
            sampleBufferOut: &sample,
        )
        guard status == noErr, let sample else { return nil }
        guard CMSampleBufferSetDataBufferFromAudioBufferList(
            sample,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0,
            bufferList: buffers,
        ) == noErr, CMSampleBufferSetDataReady(sample) == noErr else { return nil }
        return sample
    }
}
