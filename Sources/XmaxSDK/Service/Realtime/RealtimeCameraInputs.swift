//
//  RealtimeCameraInputs.swift
//  XmaxSDK
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

/// The camera used to create a local camera stream.
public enum RealtimeCamera: Equatable, Sendable {

    /// Selects a camera at the requested position.
    case position(CameraPosition)

    /// Selects a camera by its identifier from `MediaDevices.listCameraDevices()`.
    case device(id: String)
}

/// The microphone used when a local camera stream connects.
public enum RealtimeMicrophone: Equatable, Sendable {

    /// Leaves microphone capture disabled.
    case disabled

    /// Uses the system's current audio input routing.
    case systemDefault

    /// Selects an input port by its identifier from `MediaDevices.listMicrophoneDevices()`.
    case device(id: String)
}

/// A clockwise correction relative to the camera's automatically oriented output.
public enum RealtimeCameraRotation: Int, CaseIterable, Sendable {
    case rotation0 = 0
    case rotation90 = 90
    case rotation180 = 180
    case rotation270 = 270

    /// The correction angle, in degrees.
    public var degrees: Int { rawValue }

    /// Resolves rotation before the final horizontal mirror, if enabled.
    func frameRotation(relativeTo orientation: VideoRotation, mirrored: Bool) -> VideoRotation {
        let correction = mirrored ? -degrees : degrees
        return VideoRotation(rawValue: (orientation.rawValue + correction + 360) % 360) ?? orientation
    }
}

/// The input and publication settings retained by a local camera stream.
struct CameraInputConfiguration: Sendable {
    let camera: RealtimeCamera?
    let microphone: RealtimeMicrophone
    let rotation: RealtimeCameraRotation
    let mirror: Bool?
    let warmupMs: Int64

    init(
        camera: RealtimeCamera? = nil,
        microphone: RealtimeMicrophone = .disabled,
        rotation: RealtimeCameraRotation = .rotation0,
        mirror: Bool? = nil,
        warmupMs: Int64 = 0
    ) {
        self.camera = camera
        self.microphone = microphone
        self.rotation = rotation
        self.mirror = mirror
        self.warmupMs = warmupMs
    }
}
