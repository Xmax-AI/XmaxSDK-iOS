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

    /// The Volcengine transport supplied by the optional VeRTC adapter.
    case vertc
}

/// Registers the optional RTC engine factories.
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

        /// Factories registered by provider.
        var factories: [RtcProvider: Factory] = [:]
    }

    /// The process-wide registration table.
    private static let registration = Registration()

    /// Registers an adapter before creating its realtime media streams.
    ///
    /// - Parameters:
    ///   - provider: The provider implemented by the adapter.
    ///   - makeEngine: Creates an engine for an exclusive lease.
    ///   - destroyEngine: Releases the engine at the end of the lease.
    public static func register(
        provider: RtcProvider,
        makeEngine: @escaping @Sendable () -> (any RtcPlatform)?,
        destroyEngine: @escaping @Sendable () -> Void
    ) {
        let factory = Factory(
            make: { _ in makeEngine() },
            destroy: destroyEngine
        )
        replace(
            factory,
            for: provider
        )
    }

    /// Replaces the factory for future engine leases without disturbing an active engine.
    @discardableResult
    static func replace(
        _ factory: Factory?,
        for provider: RtcProvider
    ) -> Factory? {
        registration.lock.withLock {
            let previous = registration.factories[provider]
            registration.factories[provider] = factory
            return previous
        }
    }

    /// Returns the installed factory or throws if the requested adapter is unavailable.
    static func requireAdapter(
        for provider: RtcProvider
    ) throws -> Factory {
        guard let factory = registration.lock.withLock({ registration.factories[provider] }) else {
            let message = switch provider {
            case .trtc: "TRTC is unavailable. Install XmaxSDK-TRTC and call XmaxTRTC.register()"
            case .vertc: "VeRTC is unavailable. Install XmaxSDK-VeRTC and call XmaxVeRTC.register()"
            case .agora: "The Agora adapter is built in"
            }
            throw XmaxError(
                code: .rtcError,
                message: message
            )
        }
        return factory
    }
}
