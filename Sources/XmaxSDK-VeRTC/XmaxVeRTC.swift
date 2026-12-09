//
//  XmaxVeRTC.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

@_spi(RTCAdapter) import XmaxSDK

/// Enables the Volcengine RTC transport for XmaxSDK.
public enum XmaxVeRTC {

    /// Registers VeRTC before creating a realtime manager with `provider: .vertc`.
    public static func register() {
        RtcAdapterRegistry.register(
            provider: .vertc,
            makeEngine: VeRtcPlatform.create,
            destroyEngine: VeRtcPlatform.destroyEngine
        )
    }
}
