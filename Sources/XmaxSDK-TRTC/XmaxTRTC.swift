//
//  XmaxTRTC.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

#if TRTC
@_spi(RTCAdapter) import XmaxSDK
@preconcurrency import TXLiteAVSDK_TRTC

/// Registers Tencent RTC as an optional transport for XmaxSDK.
public enum XmaxTRTC {

    /// Registers TRTC before creating a local stream with a TRTC realtime manager.
    public static func register() {
        RtcAdapterRegistry.register(
            provider: .trtc,
            makeEngine: { TrtcRtcPlatform(cloud: TRTCCloud.sharedInstance()) },
            destroyEngine: { TRTCCloud.destroySharedInstance() }
        )
    }
}
#endif
