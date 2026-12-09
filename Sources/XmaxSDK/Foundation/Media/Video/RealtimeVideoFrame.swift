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

    /// The maximum SEI payload size in bytes.
    static let maximumSize = 128

    /// Characters excluded from the URL-safe task identifier.
    private static let invalidTaskIDCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    ).inverted

    /// The task identifier with its original query parameters.
    let taskID: String

    /// The input frame number within the task.
    let frameID: Int64?

    /// The task identifier used to compare frames with the active task.
    var baseTaskID: Substring { taskID.prefix { $0 != "?" } }

    /// The keys used by legacy JSON payloads.
    private enum CodingKeys: String, CodingKey {

        /// The task identifier.
        case taskID = "taskId"

        /// The input frame number.
        case frameID = "frameId"
    }

    /// Creates a frame's generation identity.
    init(
        taskID: String,
        frameID: Int64?
    ) {
        self.taskID = taskID
        self.frameID = frameID
    }

    /// Reads generation identity from keyed metadata.
    public init(
        from decoder: any Decoder
    ) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        taskID = try values.decode(String.self, forKey: .taskID)
        frameID = try? values.decode(Int64.self, forKey: .frameID)
    }

    /// Encodes the task identifier with the frame number as a `frameId` query parameter.
    ///
    /// - Returns: The UTF-8 payload, or `nil` if it exceeds the size limit.
    public func encode() -> Data? {
        let payload: String
        if let frameID {
            let separator = taskID.contains("?") ? "&" : "?"
            payload = "\(taskID)\(separator)frameId=\(frameID)"
        } else {
            payload = taskID
        }

        let data = Data(payload.utf8)
        return data.count <= Self.maximumSize ? data : nil
    }

    /// Reads the identity from a task identifier, with or without a query, or from legacy JSON.
    ///
    /// - Parameter data: The SEI payload attached to the frame.
    /// - Returns: The identity, or `nil` if the payload is invalid or lacks a task identifier.
    public static func decode(
        _ data: Data
    ) -> Self? {
        guard !data.isEmpty, data.count <= maximumSize else { return nil }
        if let payload = String(data: data, encoding: .utf8), payload.hasPrefix("task-") {
            return decodeTaskURL(payload)
        }

        guard let metadata = try? JSONDecoder().decode(Self.self, from: data),
            !metadata.taskID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return metadata
    }

    /// Extracts the frame number while retaining the task's other query parameters.
    private static func decodeTaskURL(
        _ payload: String
    ) -> Self? {
        let baseTaskID = payload.prefix { $0 != "?" }
        guard baseTaskID.utf8.count > "task-".utf8.count,
            baseTaskID.rangeOfCharacter(from: invalidTaskIDCharacters) == nil,
            var components = URLComponents(string: payload), components.fragment == nil
        else { return nil }

        let queryItems = components.queryItems ?? []
        let frameID = queryItems.first(where: { $0.name == "frameId" })?.value.flatMap(Int64.init)
        let taskQueryItems = queryItems.filter { $0.name != "frameId" }
        components.queryItems = taskQueryItems.isEmpty ? nil : taskQueryItems
        guard let taskID = components.string else { return nil }
        return Self(
            taskID: taskID,
            frameID: frameID
        )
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
