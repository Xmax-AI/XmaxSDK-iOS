//
//  RtcProvider.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import Foundation

/// The transport used for a realtime session.
public enum RtcProvider: String, Sendable {

    /// The built-in Agora transport.
    case agora

    /// The Tencent transport supplied by the optional TRTC adapter.
    case trtc
}

/// Registers the process-wide TRTC engine factory.
@_spi(RTCAdapter)
public enum RtcAdapterRegistry {

    /// A registered engine factory and its matching destructor.
    struct Factory: Sendable {
        /// Creates the engine for one exclusive lease.
        let make: @Sendable (String) -> (any RtcPlatform)?

        /// Destroys the underlying singleton.
        let destroy: @Sendable () -> Void
    }

    /// Protects registration and lookup across client instances.
    private final class Registration: @unchecked Sendable {
        /// Serializes factory changes.
        let lock = NSLock()

        /// The factory registered by the adapter.
        var factory: Factory?
    }

    /// The optional TRTC factory.
    private static let trtc = Registration()

    /// Registers the adapter factories before opening a TRTC session.
    public static func registerTRTC(
        makeEngine: @escaping @Sendable () -> (any RtcPlatform)?,
        destroyEngine: @escaping @Sendable () -> Void
    ) {
        replaceTRTC(Factory(make: { _ in makeEngine() }, destroy: destroyEngine))
    }

    /// Replaces the factory for future engine leases without disturbing an active engine.
    @discardableResult
    static func replaceTRTC(
        _ factory: Factory?
    ) -> Factory? {
        trtc.lock.withLock {
            let previous = trtc.factory
            trtc.factory = factory
            return previous
        }
    }

    /// Returns the installed TRTC factory or throws if the adapter is unavailable.
    static func requireTRTC() throws -> Factory {
        guard let factory = trtc.lock.withLock({ trtc.factory }) else {
            throw XmaxError(
                code: .rtcError,
                message: "TRTC is unavailable. Install XmaxSDK-TRTC and call XmaxTRTC.register()"
            )
        }
        return factory
    }
}
