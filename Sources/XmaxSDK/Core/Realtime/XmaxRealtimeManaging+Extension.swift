//
//  XmaxRealtimeManaging+Extension.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Convenience methods for media creation and realtime generation.
public extension XmaxRealtimeManaging {

    /// Default registration behavior for custom manager implementations.
    func setLocalMediaFrameListener(_ listener: RealtimeMediaFrameListener?) async {}

    /// Creates a camera stream, using the selected model's default format when omitted.
    func createLocalCameraStream(
        videoFormat: RealtimeVideoFormat? = nil,
        camera: RealtimeCamera? = nil,
        microphone: RealtimeMicrophone = .disabled,
        rotation: RealtimeCameraRotation = .rotation0,
        mirror: Bool? = nil,
        warmupMs: Int64 = 0
    ) async throws -> RealtimeMediaStream {
        let format = videoFormat ?? configuration.model.defaultCameraVideoFormat
        return try await createLocalCameraStream(
            videoFormat: format, camera: camera, microphone: microphone,
            rotation: rotation, mirror: mirror, warmupMs: warmupMs
        )
    }

    /// Creates a camera stream using the selected model's dimensions for the requested ratio.
    func createLocalCameraStream(
        videoFormat ratio: RealtimeCameraRatio,
        camera: RealtimeCamera? = nil,
        microphone: RealtimeMicrophone = .disabled,
        rotation: RealtimeCameraRotation = .rotation0,
        mirror: Bool? = nil,
        warmupMs: Int64 = 0
    ) async throws -> RealtimeMediaStream {
        let format = try configuration.model.resolveCameraFormat(ratio)
        return try await createLocalCameraStream(
            videoFormat: format, camera: camera, microphone: microphone,
            rotation: rotation, mirror: mirror, warmupMs: warmupMs
        )
    }

    /// Uses the default stop behavior for managers that only implement `stopGeneration()`.
    @discardableResult
    func stopGeneration(unpublishStream: Bool) async throws -> String? {
        guard unpublishStream else {
            throw XmaxError(
                code: .invalidConfiguration,
                message: "This realtime manager cannot stop generation while keeping local publication"
            )
        }
        return try await stopGeneration()
    }

    /// Starts or updates generation using cached conditions.
    ///
    /// For the first request, use an overload that accepts a context.
    ///
    /// - Parameter faceRestoration: Whether to restore the original face. The default is `false`.
    ///
    /// - Throws: An error if no cached conditions exist or generation startup or an update fails.
    func startGeneration(
        faceRestoration: Bool = false
    ) async throws {
        try await startGeneration(
            context: nil,
            faceRestoration: faceRestoration
        )
    }

    /// Starts or updates generation without face restoration.
    ///
    /// - Parameter context: The requested conditions, or `nil` to reuse cached conditions.
    ///
    /// - Throws: An error if conditions are invalid or generation startup or an update fails.
    func startGeneration(
        context: RealtimeContext?
    ) async throws {
        try await startGeneration(
            context: context,
            faceRestoration: false
        )
    }

    /// Connects a local stream if needed and starts generation without face restoration.
    ///
    /// - Parameters:
    ///   - localStream: The active local media stream owned by this manager.
    ///   - context: The generation conditions. Required for the first request.
    ///
    /// - Returns: The remote stream for the current connection.
    ///
    /// - Throws: An error if the local stream is invalid or connection or generation startup fails.
    func startGeneration(
        localStream: RealtimeMediaStream,
        context: RealtimeContext?
    ) async throws -> RealtimeMediaStream {
        try await startGeneration(
            localStream: localStream,
            context: context,
            faceRestoration: false
        )
    }

    /// Connects a local stream if needed and starts generation using cached conditions.
    ///
    /// For the first request, use an overload that accepts a context.
    ///
    /// - Parameters:
    ///   - localStream: The active local media stream owned by this manager.
    ///   - faceRestoration: Whether to restore the original face. The default is `false`.
    ///
    /// - Returns: The remote media stream for the current RTC connection.
    ///
    /// - Throws: An error if no cached conditions exist, the stream is invalid, or connection or
    ///   generation startup fails.
    func startGeneration(
        localStream: RealtimeMediaStream,
        faceRestoration: Bool = false
    ) async throws -> RealtimeMediaStream {
        try await startGeneration(
            localStream: localStream,
            context: nil,
            faceRestoration: faceRestoration
        )
    }
}
