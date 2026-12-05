//
//  RealtimeCameraRatio.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

/// A camera framing ratio resolved to the selected model's output dimensions.
/// The model's dimensions may approximate the requested ratio.
public enum RealtimeCameraRatio: CaseIterable, Sendable {

    /// A 16:9 landscape frame.
    case ratio16x9

    /// A 9:16 portrait frame.
    case ratio9x16

    /// A 1:1 square frame.
    case ratio1x1

    /// A 3:4 portrait frame.
    case ratio3x4

    /// A 4:3 landscape frame.
    case ratio4x3
}
