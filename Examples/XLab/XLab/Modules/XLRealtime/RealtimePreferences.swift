import AVFoundation
import Foundation
import XmaxSDK

enum RealtimeCapturePermissions {
    static func requestCameraAndMicrophone() async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            throw XmaxError(code: .cameraPermissionDenied, message: "Camera permission is unavailable or was denied")
        }
        try Task.checkCancellation()
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw XmaxError(code: .microphonePermissionDenied, message: "Microphone permission is unavailable or was denied")
        }
        try Task.checkCancellation()
    }
}

enum RealtimePreferences {
    /// 从本地缓存读取 XLab API Key 使用的键。
    static let apiKeyStorageKey = "xlab.realtime.apiKey"

    /// 从本地缓存读取所选实时模型使用的键。
    private static let modelStorageKey = "xlab.realtime.model"

    private static let providerStorageKey = "xlab.realtime.provider"

    /// XLab 按界面语言选择服务环境：中文使用国内环境，英文使用海外环境。
    static var environment: XmaxEnvironment {
        XLLocalization.languageCode == "zh-Hans" ? .china : .global
    }

    /// XLab 可选择的实时模型。
    static var availableModels: [RealtimeModel] {
        RealtimeModel.allCases
    }

    /// XLab 当前选择的实时生成模型。
    static var selectedModel: RealtimeModel {
        get {
            let models = availableModels
            guard let rawValue = UserDefaults.standard.string(
                forKey: modelStorageKey
            ) else {
                return models[0]
            }
            if rawValue == "x2.2-preview" || rawValue == "x2.2-preview-1209" {
                return .x2_2
            }
            guard let model = RealtimeModel(rawValue: rawValue), models.contains(model) else {
                return models[0]
            }
            return model
        }
        set {
            UserDefaults.standard.set(
                newValue.rawValue,
                forKey: modelStorageKey
            )
        }
    }

    /// XLab 当前选择的 RTC 供应商，`nil` 表示自动。
    static var selectedProvider: RtcProvider? {
        get {
            UserDefaults.standard.string(forKey: providerStorageKey).flatMap(RtcProvider.init(rawValue:))
        }
        set {
            UserDefaults.standard.set(newValue?.rawValue, forKey: providerStorageKey)
        }
    }

    /// 摄像头采集使用的视频规格。
    static var cameraVideoFormat: RealtimeVideoFormat {
        selectedModel.defaultCameraVideoFormat
    }

    /// 将模型的摄像头规格映射为对应的宽高比。
    static func cameraRatio(for format: RealtimeVideoFormat) -> RealtimeCameraRatio? {
        guard format.width > 0, format.height > 0 else { return nil }
        var divisor = format.width
        var remainder = format.height
        while remainder != 0 {
            (divisor, remainder) = (remainder, divisor % remainder)
        }
        return switch (format.width / divisor, format.height / divisor) {
        case (16, 9), (20, 11): .ratio16x9
        case (9, 16), (11, 20): .ratio9x16
        case (1, 1): .ratio1x1
        case (3, 4): .ratio3x4
        case (4, 3): .ratio4x3
        default: nil
        }
    }

    static func cameraAspectRatioLabel(for ratio: RealtimeCameraRatio) -> String {
        switch ratio {
        case .ratio16x9: "16:9"
        case .ratio9x16: "9:16"
        case .ratio1x1: "1:1"
        case .ratio3x4: "3:4"
        case .ratio4x3: "4:3"
        }
    }
}
