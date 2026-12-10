//
//  RealtimeConfiguration.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

/// The model, frame interpolation, and adaptive quality settings for a realtime manager.
public struct RealtimeConfiguration: Equatable, Sendable {

    /// The built-in model whose media settings are used locally.
    public let model: RealtimeModel

    /// The model identifier sent to the service when opening a session.
    let requestedModelID: String

    /// Whether remote frame interpolation is initially enabled.
    public let isFrameInterpolationEnabled: Bool

    /// Whether uplink and downlink quality levels adapt automatically.
    ///
    /// When disabled, each connection starts at L1. Manual changes remain available.
    public let isAdaptiveQualityEnabled: Bool

    /// The requested RTC provider, or `nil` for the default Agora connection.
    public let provider: RtcProvider?

    /// Whether the requested model supports RTC retries and HTTP signaling relay.
    var redundantSignalingEnabled: Bool {
        requestedModelID == RealtimeModel.x2_1.rawValue
            || requestedModelID == RealtimeModel.x2_2_preview.rawValue
            || requestedModelID == RealtimeModel.x2_2_preview_1209.rawValue
    }

    /// Creates a realtime configuration for a built-in model.
    public init(
        model: RealtimeModel,
        isFrameInterpolationEnabled: Bool = true,
        isAdaptiveQualityEnabled: Bool = true,
        provider: RtcProvider? = nil
    ) {
        self.init(
            requestedModelID: model.rawValue,
            isFrameInterpolationEnabled: isFrameInterpolationEnabled,
            isAdaptiveQualityEnabled: isAdaptiveQualityEnabled,
            provider: provider
        )
    }

    /// Creates a realtime configuration for a service model identifier.
    ///
    /// The identifier is sent unchanged. Unknown identifiers use X2.1 media settings locally.
    /// - Throws: An `XmaxError` with code `.invalidConfiguration` if the identifier is blank.
    public init(
        model: String,
        isFrameInterpolationEnabled: Bool = true,
        isAdaptiveQualityEnabled: Bool = true,
        provider: RtcProvider? = nil
    ) throws {
        guard !model.allSatisfy(\.isWhitespace) else {
            throw XmaxError(code: .invalidConfiguration, message: "Model ID must not be blank")
        }
        self.init(
            requestedModelID: model,
            isFrameInterpolationEnabled: isFrameInterpolationEnabled,
            isAdaptiveQualityEnabled: isAdaptiveQualityEnabled,
            provider: provider
        )
    }

    private init(
        requestedModelID: String,
        isFrameInterpolationEnabled: Bool,
        isAdaptiveQualityEnabled: Bool,
        provider: RtcProvider?
    ) {
        self.requestedModelID = requestedModelID
        model = RealtimeModel(rawValue: requestedModelID) ?? .x2_1
        self.isFrameInterpolationEnabled = isFrameInterpolationEnabled
        self.isAdaptiveQualityEnabled = isAdaptiveQualityEnabled
        self.provider = provider
    }
}
