//
//  XmaxStorageProgressHandler.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

/// Byte progress for a file transfer.
public struct XmaxStorageProgress: Equatable, Sendable {

    /// The number of bytes transferred.
    public let completedBytes: Int64

    /// The total byte count, which may be nonpositive when the size is unknown.
    public let totalBytes: Int64

    /// The completion ratio in `0...1`, or zero when the total is unknown or zero.
    public var fractionCompleted: Float {
        guard totalBytes > 0 else { return 0 }

        let fraction = Double(completedBytes) / Double(totalBytes)
        return Float(min(max(fraction, 0), 1))
    }

    /// Creates progress from byte counts.
    public init(
        completedBytes: Int64,
        totalBytes: Int64
    ) {
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
    }
}

/// Receives transfer progress, potentially off the main thread.
public typealias XmaxStorageProgressHandler = @Sendable (XmaxStorageProgress) -> Void
