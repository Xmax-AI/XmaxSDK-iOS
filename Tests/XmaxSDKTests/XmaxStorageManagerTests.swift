//
//  XmaxStorageManagerTests.swift
//  XmaxSDK
//  Repo: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/WengYuehTing
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import Foundation
import XCTest
@testable import XmaxSDK

final class XmaxStorageManagerTests: XCTestCase {
    func testUploadImageDelegatesDataAndConvertsProgressAndResult() async throws {
        let service = XmaxStorageServiceStub()
        let manager: any XmaxStorageManaging = XmaxStorageManager(storageService: service)
        let progressRecorder = XmaxStorageProgressRecorder()
        let data = Data("image".utf8)

        let result = try await manager.uploadImage(
            data,
            fileName: "image.png",
            contentType: "image/png",
            progress: progressRecorder.handler
        )

        XCTAssertEqual(
            service.calls,
            [
                .uploadImage(
                    data: data,
                    fileName: "image.png",
                    contentType: "image/png",
                    safetyCheck: false,
                    compression: true,
                    hasProgress: true
                )
            ]
        )
        XCTAssertEqual(
            progressRecorder.values,
            [
                XmaxStorageProgress(
                    completedBytes: 25,
                    totalBytes: 100
                )
            ]
        )
        XCTAssertEqual(
            result,
            XmaxUploadedFile(
                url: URL(string: "https://example.com/file")!,
                objectKey: "uploads/file",
                etag: "etag"
            )
        )
    }

    func testUploadImageFileDefaultsToCompression() async throws {
        let service = XmaxStorageServiceStub()
        let manager: any XmaxStorageManaging = XmaxStorageManager(storageService: service)
        let fileURL = URL(fileURLWithPath: "/tmp/image.heic")

        _ = try await manager.uploadImage(
            at: fileURL,
            progress: { _ in }
        )

        XCTAssertEqual(service.calls, [
            .uploadImageFile(
                fileURL: fileURL,
                contentType: nil,
                safetyCheck: false,
                compression: true,
                hasProgress: true
            )
        ])
    }

    func testUploadImageFileForwardsSafetyAndCompressionOptions() async throws {
        let service = XmaxStorageServiceStub()
        let manager = XmaxStorageManager(storageService: service)
        let fileURL = URL(fileURLWithPath: "/tmp/image.heic")

        _ = try await manager.uploadImage(
            at: fileURL,
            safetyCheck: true,
            compression: false
        )

        XCTAssertEqual(
            service.calls,
            [
                .uploadImageFile(
                    fileURL: fileURL,
                    contentType: nil,
                    safetyCheck: true,
                    compression: false,
                    hasProgress: false
                )
            ]
        )
    }

    func testUploadVideoFileDelegatesOptionalContentType() async throws {
        let service = XmaxStorageServiceStub()
        let manager = XmaxStorageManager(storageService: service)
        let fileURL = URL(fileURLWithPath: "/tmp/video.mov")

        _ = try await manager.uploadVideo(
            at: fileURL,
            contentType: "video/quicktime"
        )

        XCTAssertEqual(
            service.calls,
            [
                .uploadVideoFile(
                    fileURL: fileURL,
                    contentType: "video/quicktime",
                    hasProgress: false
                )
            ]
        )
    }

    func testDownloadImageDelegatesURLsAndConvertsResult() async throws {
        let service = XmaxStorageServiceStub()
        let manager = XmaxStorageManager(storageService: service)
        let remoteURL = URL(string: "https://example.com/image.png")!
        let destinationURL = URL(fileURLWithPath: "/tmp/image.png")

        let result = try await manager.downloadImage(
            from: remoteURL,
            to: destinationURL
        )

        XCTAssertEqual(
            service.calls,
            [
                .downloadImage(
                    remoteURL: remoteURL,
                    destinationURL: destinationURL,
                    hasProgress: false
                )
            ]
        )
        XCTAssertEqual(
            result,
            XmaxDownloadedFile(
                fileURL: destinationURL,
                byteCount: 512
            )
        )
    }

    func testUploadsAcceptFilesystemPaths() async throws {
        let service = XmaxStorageServiceStub()
        let manager: any XmaxStorageManaging = XmaxStorageManager(storageService: service)
        let imageURL = URL(fileURLWithPath: "/tmp/input #1.heic")
        let videoURL = URL(fileURLWithPath: "/tmp/input #1.mov")

        _ = try await manager.uploadImage(
            filePath: imageURL.path,
            safetyCheck: true,
            progress: { _ in }
        )
        _ = try await manager.uploadVideo(filePath: videoURL.path)

        XCTAssertEqual(
            service.calls,
            [
                .uploadImageFile(
                    fileURL: imageURL,
                    contentType: nil,
                    safetyCheck: true,
                    compression: true,
                    hasProgress: true
                ),
                .uploadVideoFile(
                    fileURL: videoURL,
                    contentType: nil,
                    hasProgress: false
                )
            ]
        )
    }

    func testDownloadsAcceptURLStringsAndFilesystemPaths() async throws {
        let service = XmaxStorageServiceStub()
        let manager: any XmaxStorageManaging = XmaxStorageManager(storageService: service)
        let remoteImage = URL(string: "https://example.com/image.png")!
        let remoteVideo = URL(string: "https://example.com/video.mp4")!
        let imageURL = URL(fileURLWithPath: "/tmp/download #1.png")
        let videoURL = URL(fileURLWithPath: "/tmp/download #1.mp4")
        let progressRecorder = XmaxStorageProgressRecorder()

        let image = try await manager.downloadImage(
            remoteURL: remoteImage.absoluteString,
            destinationPath: imageURL.path
        )
        let video = try await manager.downloadVideo(
            remoteURL: remoteVideo.absoluteString,
            destinationPath: videoURL.path,
            progress: progressRecorder.handler
        )

        XCTAssertEqual(
            service.calls,
            [
                .downloadImage(
                    remoteURL: remoteImage,
                    destinationURL: imageURL,
                    hasProgress: false
                ),
                .downloadVideo(
                    remoteURL: remoteVideo,
                    destinationURL: videoURL,
                    hasProgress: true
                )
            ]
        )
        XCTAssertEqual(image.fileURL, imageURL)
        XCTAssertEqual(video.fileURL, videoURL)
        XCTAssertEqual(progressRecorder.values.first?.fractionCompleted, 1)
    }

    func testProgressClampsByteRatiosAndReportsZeroForUnknownTotals() {
        let samples: [(completedBytes: Int64, totalBytes: Int64, fraction: Float)] = [
            (25, 100, 0.25),
            (150, 100, 1),
            (-25, 100, 0),
            (25, 0, 0),
            (25, -1, 0),
        ]

        for sample in samples {
            let progress = XmaxStorageProgress(
                completedBytes: sample.completedBytes,
                totalBytes: sample.totalBytes
            )
            XCTAssertEqual(progress.fractionCompleted, sample.fraction)
        }
    }

    func testManagerMapsUnknownServiceErrorToXmaxError() async {
        let service = XmaxStorageServiceStub(
            error: NSError(
                domain: "XmaxStorageManagerTests",
                code: 7,
                userInfo: [NSLocalizedDescriptionKey: "Unexpected failure"]
            )
        )
        let manager = XmaxStorageManager(storageService: service)

        do {
            _ = try await manager.uploadVideo(
                Data("video".utf8),
                fileName: "video.mp4",
                contentType: "video/mp4"
            )
            XCTFail("Expected storage manager operation to fail")
        } catch {
            XCTAssertEqual(
                error as? XmaxError,
                XmaxError(
                    code: .internalError,
                    message: "Unexpected failure"
                )
            )
        }
    }
}

private enum XmaxStorageServiceCall: Equatable, Sendable {
    case uploadImage(
        data: Data,
        fileName: String,
        contentType: String,
        safetyCheck: Bool,
        compression: Bool,
        hasProgress: Bool
    )
    case uploadImageFile(
        fileURL: URL,
        contentType: String?,
        safetyCheck: Bool,
        compression: Bool,
        hasProgress: Bool
    )
    case uploadVideo(
        data: Data,
        fileName: String,
        contentType: String,
        hasProgress: Bool
    )
    case uploadVideoFile(
        fileURL: URL,
        contentType: String?,
        hasProgress: Bool
    )
    case downloadImage(
        remoteURL: URL,
        destinationURL: URL,
        hasProgress: Bool
    )
    case downloadVideo(
        remoteURL: URL,
        destinationURL: URL,
        hasProgress: Bool
    )
}

private final class XmaxStorageServiceStub:
    StorageServicing,
    @unchecked Sendable {

    // 测试配置
    private let error: (any Error)?

    // 并发状态
    private let lock = NSLock()
    private var storedCalls: [XmaxStorageServiceCall] = []

    init(error: (any Error)? = nil) {
        self.error = error
    }

    var calls: [XmaxStorageServiceCall] {
        lock.withLock { storedCalls }
    }

    func uploadImage(
        data: Data,
        fileName: String,
        contentType: String,
        safetyCheck: Bool,
        compression: Bool,
        progress: StorageProgressListener?
    ) async throws -> StoredFile {
        try uploadResult(
            call: .uploadImage(
                data: data,
                fileName: fileName,
                contentType: contentType,
                safetyCheck: safetyCheck,
                compression: compression,
                hasProgress: progress != nil
            ),
            progress: progress
        )
    }

    func uploadImageFile(
        fileURL: URL,
        contentType: String?,
        safetyCheck: Bool,
        compression: Bool,
        progress: StorageProgressListener?
    ) async throws -> StoredFile {
        try uploadResult(
            call: .uploadImageFile(
                fileURL: fileURL,
                contentType: contentType,
                safetyCheck: safetyCheck,
                compression: compression,
                hasProgress: progress != nil
            ),
            progress: progress
        )
    }

    func uploadVideo(
        data: Data,
        fileName: String,
        contentType: String,
        progress: StorageProgressListener?
    ) async throws -> StoredFile {
        try uploadResult(
            call: .uploadVideo(
                data: data,
                fileName: fileName,
                contentType: contentType,
                hasProgress: progress != nil
            ),
            progress: progress
        )
    }

    func uploadVideoFile(
        fileURL: URL,
        contentType: String?,
        progress: StorageProgressListener?
    ) async throws -> StoredFile {
        try uploadResult(
            call: .uploadVideoFile(
                fileURL: fileURL,
                contentType: contentType,
                hasProgress: progress != nil
            ),
            progress: progress
        )
    }

    func downloadImage(
        remoteURL: URL,
        destinationURL: URL,
        progress: StorageProgressListener?
    ) async throws -> DownloadedFile {
        try downloadResult(
            call: .downloadImage(
                remoteURL: remoteURL,
                destinationURL: destinationURL,
                hasProgress: progress != nil
            ),
            destinationURL: destinationURL,
            progress: progress
        )
    }

    func downloadVideo(
        remoteURL: URL,
        destinationURL: URL,
        progress: StorageProgressListener?
    ) async throws -> DownloadedFile {
        try downloadResult(
            call: .downloadVideo(
                remoteURL: remoteURL,
                destinationURL: destinationURL,
                hasProgress: progress != nil
            ),
            destinationURL: destinationURL,
            progress: progress
        )
    }
}

private extension XmaxStorageServiceStub {
    func uploadResult(
        call: XmaxStorageServiceCall,
        progress: StorageProgressListener?
    ) throws -> StoredFile {
        try record(call)
        progress?(25, 100)
        return StoredFile(
            url: URL(string: "https://example.com/file")!,
            objectKey: "uploads/file",
            etag: "etag"
        )
    }

    func downloadResult(
        call: XmaxStorageServiceCall,
        destinationURL: URL,
        progress: StorageProgressListener?
    ) throws -> DownloadedFile {
        try record(call)
        progress?(512, 512)
        return DownloadedFile(
            fileURL: destinationURL,
            byteCount: 512
        )
    }

    func record(_ call: XmaxStorageServiceCall) throws {
        try lock.withLock {
            storedCalls.append(call)
            if let error {
                throw error
            }
        }
    }
}

private final class XmaxStorageProgressRecorder: @unchecked Sendable {

    // 并发状态
    private let lock = NSLock()
    private var storedValues: [XmaxStorageProgress] = []

    var values: [XmaxStorageProgress] {
        lock.withLock { storedValues }
    }

    var handler: XmaxStorageProgressHandler {
        { [weak self] progress in
            self?.lock.withLock {
                self?.storedValues.append(progress)
            }
        }
    }
}
