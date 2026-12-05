//
//  MediaDevices.swift
//  XmaxSDK
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import AVFoundation

/// A camera reported by AVFoundation.
public struct CameraDevice: Equatable, Sendable {
    public let id: String
    public let name: String
    public let position: CameraPosition?
    public let isExternal: Bool
}

/// An audio input port reported by the current audio session.
public struct MicrophoneDevice: Equatable, Sendable {
    public let id: String
    public let name: String
    public let type: String
}

/// Queries available media devices without starting capture or requesting permission.
public enum MediaDevices {

    /// Returns the video input devices currently exposed by AVFoundation.
    public static func listCameraDevices() async -> [CameraDevice] {
        captureDevices().map(describeCamera)
    }

    /// Returns inputs available for the audio session's current category and mode.
    /// Use a recording-capable audio session category to list selectable input ports.
    public static func listMicrophoneDevices() async -> [MicrophoneDevice] {
        (AVAudioSession.sharedInstance().availableInputs ?? []).map { input in
            MicrophoneDevice(id: input.uid, name: input.portName, type: input.portType.rawValue)
        }
    }

    static func captureDevices() -> [AVCaptureDevice] {
        var types: [AVCaptureDevice.DeviceType] = [
            .builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera,
            .builtInTrueDepthCamera, .builtInDualCamera, .builtInDualWideCamera, .builtInTripleCamera
        ]
        if #available(iOS 17.0, *) {
            types.append(.external)
        }
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
    }

    static func describeCamera(_ device: AVCaptureDevice) -> CameraDevice {
        let position: CameraPosition?
        switch device.position {
        case .front: position = .front
        case .back: position = .back
        default: position = nil
        }
        let isExternal: Bool
        if #available(iOS 17.0, *) {
            isExternal = device.deviceType == .external
        } else {
            isExternal = false
        }
        return CameraDevice(id: device.uniqueID, name: device.localizedName, position: position, isExternal: isExternal)
    }
}

/// Routes the SDK microphone to an explicit input while preserving the app's preference.
struct MicrophoneInputRouting: Sendable {
    let availableIDs: @Sendable () -> [String]
    let preferredID: @Sendable () -> String?
    let activeID: @Sendable () -> String?
    let setPreferredID: @Sendable (String?) throws -> Void

    static let live = MicrophoneInputRouting(
        availableIDs: { (AVAudioSession.sharedInstance().availableInputs ?? []).map(\.uid) },
        preferredID: { AVAudioSession.sharedInstance().preferredInput?.uid },
        activeID: { AVAudioSession.sharedInstance().currentRoute.inputs.first?.uid },
        setPreferredID: { id in
            let session = AVAudioSession.sharedInstance()
            let input = session.availableInputs?.first { $0.uid == id }
            if id != nil, input == nil {
                throw XmaxError(code: .invalidConfiguration, message: "The selected microphone is unavailable")
            }
            try session.setPreferredInput(input)
        }
    )
}
