//
//  CameraCaptureManaging.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import Foundation

/// The camera frame's orientation in its window.
enum CameraOrientation: Sendable {

    /// Portrait with the device's top edge up.
    case portrait

    /// Upside-down portrait.
    case portraitUpsideDown

    /// The interface's left landscape orientation.
    case landscapeLeft

    /// The interface's right landscape orientation.
    case landscapeRight

    /// Whether the orientation is landscape.
    var isLandscape: Bool {
        self == .landscapeLeft || self == .landscapeRight
    }

    /// The rotation from portrait, unmirrored capture to the window orientation.
    var frameRotation: VideoRotation {
        switch self {
        case .portrait:
            .rotation0
        case .portraitUpsideDown:
            .rotation180
        case .landscapeLeft:
            .rotation270
        case .landscapeRight:
            .rotation90
        }
    }
}

/// An interface for camera capture and raw video frames.
protocol CameraCaptureManaging: Sendable {

    /// Resolves the requested camera, preferring a front-facing camera for automatic selection.
    func resolveCamera(_ selection: RealtimeCamera?, frameRate: Int) throws -> CameraDevice

    /// Starts capture with upright NV12 frames at the requested dimensions.
    ///
    /// - Parameters:
    ///   - videoFormat: The output pixel format and dimensions.
    ///   - frameRate: The capture frame rate.
    ///   - camera: The resolved camera device.
    ///   - orientation: The initial interface orientation.
    ///   - rotation: The clockwise correction relative to that orientation.
    ///   - mirrored: Whether to mirror the final video pixels horizontally.
    ///   - frameListener: The frame handler, called on the capture queue.
    ///   - errorListener: The capture failure handler.
    ///
    /// - Throws: An error if the device or format is unavailable or capture cannot start.
    func start(
        videoFormat: VideoFormat,
        frameRate: Int,
        camera: CameraDevice,
        orientation: CameraOrientation,
        rotation: RealtimeCameraRotation,
        mirrored: Bool,
        frameListener: @escaping @Sendable (VideoFrame) throws -> Void,
        errorListener: @escaping XmaxErrorListener
    ) async throws

    /// Switches cameras while retaining output dimensions and frame rate.
    ///
    /// - Parameters:
    ///   - camera: The resolved camera device.
    ///   - mirrored: Whether to mirror the final video pixels horizontally.
    ///
    /// - Throws: An error if the camera is unavailable or switching fails.
    func switchCamera(
        to camera: CameraDevice,
        mirrored: Bool
    ) async throws

    /// Updates output dimensions and capture frame rate while retaining the camera and listeners.
    ///
    /// - Parameters:
    ///   - videoFormat: The new NV12 output format.
    ///   - frameRate: The capture frame rate to apply.
    ///
    /// - Throws: An error if capture is inactive, the format is unsupported, or configuration
    ///   fails.
    func updateFormat(
        _ videoFormat: VideoFormat,
        frameRate: Int
    ) async throws

    /// Updates frame orientation and dimensions without changing capture frame rate.
    ///
    /// - Parameters:
    ///   - orientation: The window's interface orientation.
    ///   - videoFormat: The upright output dimensions and pixel format.
    ///
    /// - Throws: An error if capture has stopped.
    func updateOrientation(
        _ orientation: CameraOrientation,
        videoFormat: VideoFormat
    ) async throws

    /// Stops capture and waits for pending frames before releasing the device.
    func stop() async
}
