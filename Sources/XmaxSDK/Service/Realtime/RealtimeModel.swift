//
//  RealtimeModel.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

/// A realtime generation model supported by XmaxSDK.
public enum RealtimeModel: String, CaseIterable, Sendable {

    /// The X2.1 realtime generation model.
    @available(*, deprecated, renamed: "x2_2", message: "X2.1 will be phased out.")
    case x2_1 = "x2.1"

    /// The X2.1 Flash realtime generation model.
    @available(*, deprecated, renamed: "x2_2_flash", message: "X2.1 Flash will be phased out.")
    case x2_1_flash = "x2.1-flash"

    /// The X2.2 realtime generation model.
    case x2_2 = "x2.2"

    /// The X2.2 Flash realtime generation model.
    case x2_2_flash = "x2.2-flash"

    /// The built-in models available for session creation.
    public static let allCases: [Self] = [.x2_1, .x2_1_flash, .x2_2, .x2_2_flash]

    /// The model's display name.
    public var displayName: String {
        switch self {
        case .x2_1: "X2.1"
        case .x2_1_flash: "X2.1-Flash"
        case .x2_2: "X2.2"
        case .x2_2_flash: "X2.2-Flash"
        }
    }

    /// The supported frame dimensions and recommended frame rates.
    ///
    /// Camera dimensions must match an entry exactly. Images and videos retain their media aspect
    /// ratio and use the closest generation canvas. An empty array allows variable canvas
    /// dimensions, resolved using pixel limits and alignment.
    public var supportedVideoFormats: [RealtimeVideoFormat] {
        cameraSizes.map { cameraFormat(width: $0.width, height: $0.height) }
    }

    /// The minimum local media and uplink area, in pixels; also limits variable generation canvases.
    public var minimumInputPixels: Int {
        200000
    }

    /// The maximum local media area, in pixels; also limits variable generation canvases.
    public var maximumInputPixels: Int {
        switch self {
        case .x2_1, .x2_2: 2_100_000
        case .x2_1_flash, .x2_2_flash: 960 * 960
        }
    }

    /// The dimension alignment, in pixels, used to resolve variable generation canvases.
    public var inputSizeAlignment: Int {
        32
    }

    /// The frame rate used for image and video output and the default camera format.
    public var defaultFrameRate: Int {
        30
    }

    /// The default camera capture format.
    public var defaultCameraVideoFormat: RealtimeVideoFormat {
        switch self {
        case .x2_1, .x2_2: cameraFormat(width: 1080, height: 1920)
        case .x2_1_flash, .x2_2_flash: cameraFormat(width: 704, height: 1280)
        }
    }

    /// Resolves the model's supported dimensions for a requested framing ratio.
    func resolveCameraFormat(_ ratio: RealtimeCameraRatio) throws -> RealtimeVideoFormat {
        guard let size = cameraSizes.first(where: { $0.ratio == ratio }) else {
            throw XmaxError(
                code: .invalidConfiguration,
                message: "Model \(rawValue) does not support camera ratio \(ratio)"
            )
        }
        return cameraFormat(width: size.width, height: size.height)
    }

    private var cameraSizes: [(ratio: RealtimeCameraRatio, width: Int, height: Int)] {
        switch self {
        case .x2_1, .x2_2:
            [
                (.ratio16x9, 1920, 1080),
                (.ratio9x16, 1080, 1920),
                (.ratio1x1, 1408, 1408),
                (.ratio3x4, 1152, 1536),
                (.ratio4x3, 1536, 1152)
            ]
        case .x2_1_flash, .x2_2_flash:
            [
                (.ratio9x16, 704, 1280),
                (.ratio16x9, 1280, 704),
                (.ratio1x1, 960, 960),
                (.ratio4x3, 1024, 768),
                (.ratio3x4, 768, 1024)
            ]
        }
    }

    private func cameraFormat(width: Int, height: Int) -> RealtimeVideoFormat {
        RealtimeVideoFormat(
            width: width,
            height: height,
            fps: defaultFrameRate
        )
    }
}
