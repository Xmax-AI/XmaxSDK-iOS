//
//  CameraCaptureManagingStub.swift
//  XmaxSDK
//  Repo: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/WengYuehTing
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import Foundation
@_spi(RTCAdapter) @testable import XmaxSDK

final class CameraCaptureManagingStub: CameraCaptureManaging, @unchecked Sendable {
    enum Call: Equatable {
        case start(VideoFormat, Int, CameraPosition?)
        case setRotation(RealtimeCameraRotation)
        case updateOrientation(CameraOrientation, VideoFormat)
        case stop
    }

    // 测试配置
    let startError: (any Error)?
    private let startHandler: (@Sendable (VideoFormat, CameraDevice) async throws -> Void)?
    private let devices: [CameraDevice]

    struct CaptureOptions: Equatable {
        let camera: CameraDevice
        let rotation: RealtimeCameraRotation
        let mirrored: Bool
    }

    // 调用记录
    private let lock = NSLock()
    private var recordedCalls: [Call] = []
    private var errorListener: XmaxErrorListener?
    private var frameListener: (@Sendable (VideoFrame) throws -> Void)?
    private var storedOptions: CaptureOptions?

    init(
        startError: (any Error)? = nil,
        startHandler: (@Sendable (VideoFormat, CameraDevice) async throws -> Void)? = nil,
        devices: [CameraDevice] = [
            CameraDevice(id: "front", name: "Front", position: .front, isExternal: false),
            CameraDevice(id: "back", name: "Back", position: .back, isExternal: false)
        ]
    ) {
        self.startError = startError
        self.startHandler = startHandler
        self.devices = devices
    }

    var calls: [Call] { lock.withLock { recordedCalls } }
    var options: CaptureOptions? { lock.withLock { storedOptions } }
    var currentFrameListener: (@Sendable (VideoFrame) throws -> Void)? {
        lock.withLock { frameListener }
    }

    func resolveCamera(_ selection: RealtimeCamera?, frameRate: Int) throws -> CameraDevice {
        let device: CameraDevice?
        switch selection {
        case .position(let position): device = devices.first { $0.position == position }
        case .device(let id): device = devices.first { $0.id == id }
        case nil: device = devices.first { $0.position == .front } ?? devices.first
        }
        guard let device else { throw XmaxError(code: .mediaError, message: "Camera unavailable") }
        return device
    }

    func start(
        videoFormat: VideoFormat,
        frameRate: Int,
        camera: CameraDevice,
        orientation: CameraOrientation,
        rotation: RealtimeCameraRotation,
        mirrored: Bool,
        frameListener: @escaping @Sendable (VideoFrame) throws -> Void,
        errorListener: @escaping XmaxErrorListener
    ) async throws {
        lock.withLock {
            recordedCalls.append(.start(videoFormat, frameRate, camera.position))
            storedOptions = CaptureOptions(camera: camera, rotation: rotation, mirrored: mirrored)
            self.frameListener = frameListener
            self.errorListener = errorListener
        }
        if let startError { throw startError }
        try await startHandler?(videoFormat, camera)
    }

    func stop() async {
        lock.withLock {
            recordedCalls.append(.stop)
            frameListener = nil
            errorListener = nil
        }
    }

    func updateOrientation(_ orientation: CameraOrientation, videoFormat: VideoFormat) async throws {
        lock.withLock { recordedCalls.append(.updateOrientation(orientation, videoFormat)) }
    }

    func setRotation(
        _ rotation: RealtimeCameraRotation,
        onApplied: @escaping @Sendable () -> Void
    ) async throws {
        try Task.checkCancellation()
        try lock.withLock {
            guard let options = storedOptions, frameListener != nil else {
                throw XmaxError(code: .mediaError, message: "Camera capture is not running")
            }
            recordedCalls.append(.setRotation(rotation))
            storedOptions = CaptureOptions(camera: options.camera, rotation: rotation, mirrored: options.mirrored)
        }
        onApplied()
    }

    var currentErrorListener: XmaxErrorListener? {
        lock.withLock { errorListener }
    }

    func emitError(_ error: XmaxError) {
        currentErrorListener?(error)
    }

    func emitFrame(_ frame: VideoFrame) throws {
        try currentFrameListener?(frame)
    }
}
