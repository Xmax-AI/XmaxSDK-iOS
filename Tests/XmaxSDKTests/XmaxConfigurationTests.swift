//
//  XmaxConfigurationTests.swift
//  XmaxSDK
//  Repo: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/WengYuehTing
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import XCTest
@testable import XmaxSDK

final class XmaxConfigurationTests: XCTestCase {
    func testConfigurationTrimsAPIKey() throws {
        let configuration = XmaxConfiguration(apiKey: "  test-key\n")

        XCTAssertEqual(configuration.apiKey, "test-key")
        XCTAssertEqual(configuration.environment, .china)
        XCTAssertTrue(configuration.loggerOptions.isEmpty)
        XCTAssertNoThrow(try configuration.validate())
    }

    func testGlobalEnvironmentUsesGlobalAPIBaseURL() {
        let configuration = XmaxConfiguration(
            apiKey: "test-key",
            environment: .global
        )

        XCTAssertEqual(configuration.environment, .global)
        XCTAssertEqual(
            configuration.environment.apiBaseURL.absoluteString,
            "https://api.xmax.cloud/open/api/v1"
        )
    }

    func testRealtimeEnvironmentPreservesRegionalSessionEndpoints() {
        XCTAssertEqual(
            XmaxEnvironment.china.realtimeApiBaseURL.absoluteString,
            "https://cloud.xmax.22duck.cn/open/api/v1"
        )
        XCTAssertEqual(
            XmaxEnvironment.global.realtimeApiBaseURL.absoluteString,
            "https://api.xmax.ai/open/api/v1"
        )
    }

    func testConfigurationKeepsLoggerOptions() {
        let configuration = XmaxConfiguration(
            apiKey: "test-key",
            loggerOptions: [.business, .performance]
        )

        XCTAssertEqual(configuration.loggerOptions, .all)
    }

    func testEmptyAPIKeyFailsValidation() {
        let configuration = XmaxConfiguration(apiKey: " \n ")

        XCTAssertThrowsError(try configuration.validate()) { error in
            XCTAssertEqual(
                error as? XmaxError,
                XmaxError(
                    code: .invalidAPIKey,
                    message: "API key cannot be empty"
                )
            )
        }
    }

    func testRealtimeConfigurationKeepsModelAndEnablesInterpolationByDefault() {
        let configuration = RealtimeConfiguration(model: .x2_1)

        XCTAssertEqual(configuration.model.rawValue, "x2.1")
        XCTAssertTrue(configuration.isFrameInterpolationEnabled)
        XCTAssertTrue(configuration.isAdaptiveQualityEnabled)
    }

    func testRealtimeConfigurationCanDisableAdaptiveQuality() {
        let configuration = RealtimeConfiguration(model: .x2_1, isAdaptiveQualityEnabled: false)

        XCTAssertFalse(configuration.isAdaptiveQualityEnabled)
        XCTAssertTrue(configuration.isFrameInterpolationEnabled)
    }

    func testStringIdentifiersForBuiltInModelsUseMatchingConfiguration() throws {
        for model in RealtimeModel.allCases {
            let configuration = try RealtimeConfiguration(model: model.rawValue)
            XCTAssertEqual(configuration, RealtimeConfiguration(model: model))
            XCTAssertEqual(
                configuration.redundantSignalingEnabled,
                [.x2_1, .x2_2_preview, .x2_2_preview_1209].contains(model)
            )
        }
    }

    func testCustomModelIDUsesX21MediaSettingsAndRemainsDistinct() throws {
        let modelID = " Future-Model "
        let configuration = try RealtimeConfiguration(model: modelID)

        XCTAssertEqual(configuration.model, .x2_1)
        XCTAssertEqual(configuration.requestedModelID, modelID)
        XCTAssertFalse(configuration.redundantSignalingEnabled)
        XCTAssertNotEqual(configuration, RealtimeConfiguration(model: .x2_1))
        XCTAssertNotEqual(configuration, try RealtimeConfiguration(model: "other-model"))
    }

    func testBlankStringModelIDFailsValidation() {
        for modelID in ["", " \n\t", "\u{00A0}"] {
            XCTAssertThrowsError(try RealtimeConfiguration(model: modelID)) { error in
                XCTAssertEqual((error as? XmaxError)?.code, .invalidConfiguration)
            }
        }
    }
}
