//
//  RealtimeVideoFrame.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import CoreMedia
import CoreVideo
import Foundation

/// The task and input-frame identity carried in video SEI.
@_spi(RTCAdapter)
public struct GenerationFrameMetadata: Codable, Equatable, Sendable {
    static let maximumSize = 128

    let taskID: String
    let frameID: Int64?

    private enum CodingKeys: String, CodingKey {
        case taskID = "taskId"
        case frameID = "frameId"
    }

    init(taskID: String, frameID: Int64?) {
        self.taskID = taskID
        self.frameID = frameID
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        taskID = try values.decode(String.self, forKey: .taskID)
        frameID = try? values.decode(Int64.self, forKey: .frameID)
    }

    /// Encodes the identity as a bounded JSON payload for video SEI.
    ///
    /// - Returns: The payload, or `nil` if encoding fails or exceeds the size limit.
    public func encode() -> Data? {
        guard let data = try? JSONEncoder().encode(self), data.count <= Self.maximumSize else {
            return nil
        }
        return data
    }

    /// Reads the identity from a video frame's SEI payload.
    ///
    /// - Parameter data: The JSON payload attached to the frame.
    /// - Returns: The identity, or `nil` if the payload is invalid or lacks a task identifier.
    public static func decode(
        _ data: Data
    ) -> Self? {
        guard !data.isEmpty, data.count <= maximumSize,
            let metadata = try? JSONDecoder().decode(Self.self, from: data),
            !metadata.taskID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return metadata
    }
}

/// A processed frame from the realtime video pipeline.
public struct RealtimeVideoFrame: @unchecked Sendable {

    /// The frame's pixel buffer.
    ///
    /// The pixel format depends on the remote video pipeline. Retain the buffer until asynchronous
    /// encoding completes.
    public let pixelBuffer: CVPixelBuffer

    /// The frame's presentation time on the realtime timeline.
    ///
    /// Timestamps may not start at zero. Use the first received frame as the recording origin.
    public let presentationTimeStamp: CMTime

    /// The suggested display duration, or `.invalid` if unknown.
    public let duration: CMTime

    /// The source-frame identity, absent on frames synthesized by interpolation.
    let generationMetadata: GenerationFrameMetadata?

    /// Creates a realtime frame for display or recording.
    @_spi(RTCAdapter)
    public init(
        pixelBuffer: CVPixelBuffer,
        presentationTimeStamp: CMTime,
        duration: CMTime = .invalid,
        generationMetadata: GenerationFrameMetadata? = nil
    ) {
        self.pixelBuffer = pixelBuffer
        self.presentationTimeStamp = presentationTimeStamp
        self.duration = duration
        self.generationMetadata = generationMetadata
    }
}
