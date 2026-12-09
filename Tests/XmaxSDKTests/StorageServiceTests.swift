//
//  StorageServiceTests.swift
//  XmaxSDK
//  Repo: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/WengYuehTing
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@_spi(RTCAdapter) @testable import XmaxSDK

final class StorageServiceTests: XCTestCase {
    func testUploadImageFetchesCredentialAndBuildsSanitizedObjectKey() async throws {
        let apiService = StorageApiServiceStub(
            responses: [.success(Self.storageCredentialPayload())]
        )
        let storageManager = StorageManagerStub()
        let service = makeService(
            apiService: apiService,
            storageManager: storageManager
        )

        let original = try Self.imageData(
            width: 32,
            height: 16,
            type: .jpeg,
            orientation: .rightMirrored
        )
        let result = try await service.uploadImage(
            data: original,
            fileName: " .示例 图_.jpg ",
            contentType: " image/jpeg ",
            compression: false
        )

        XCTAssertEqual(
            apiService.requests,
            [StorageApiRequest(method: .get, path: "/cos/sts", body: nil)]
        )
        let upload = try XCTUnwrap(storageManager.uploads.first)
        XCTAssertEqual(upload.source, .data(original))
        XCTAssertEqual(
            upload.objectKey,
            "uploads/1700000000000_fixed-id_示例_图_.jpg"
        )
        XCTAssertEqual(upload.contentType, "image/jpeg")
        XCTAssertEqual(
            upload.configuration,
            StorageConfiguration(
                bucket: "bucket-1250000000",
                region: "ap-shanghai",
                endpoint: "",
                credential: StorageCredential(
                    accessKeyID: "access-key",
                    secretAccessKey: "secret-key",
                    sessionToken: "session-token"
                )
            )
        )
        XCTAssertEqual(result.objectKey, upload.objectKey)
        XCTAssertEqual(result.etag, "etag")
    }

    func testUploadImageDefaultsToJPEGAndSafetyChecksTheUploadedImage() async throws {
        let apiService = StorageApiServiceStub(
            responses: [
                .success(Self.storageCredentialPayload()),
                .success(
                    Data(
                        #"{"safe":true,"url":" https://safe.example.com/image.jpg "}"#.utf8
                    )
                )
            ]
        )
        let storageManager = StorageManagerStub()
        let service = makeService(
            apiService: apiService,
            storageManager: storageManager
        )

        let result = try await service.uploadImage(
            data: Self.imageData(width: 32, height: 16, type: .png),
            fileName: "image.png",
            contentType: "image/png",
            safetyCheck: true
        )

        let upload = try XCTUnwrap(storageManager.uploads.first)
        XCTAssertEqual(upload.objectKey, "uploads/1700000000000_fixed-id_image.jpg")
        XCTAssertEqual(upload.contentType, "image/jpeg")
        let jpeg = try Self.uploadedJPEG(upload.source)
        let image = try ImageManager().decode(jpeg)
        XCTAssertEqual(image.size, CGSize(width: 32, height: 16))
        let frame = try image.makeVideoFrame(width: 2, height: 2)
        let pixels = try XCTUnwrap(frame.planes.first).data
        XCTAssertTrue(pixels.allSatisfy { $0 >= 250 })
        XCTAssertEqual(
            result.url.absoluteString,
            "https://safe.example.com/image.jpg"
        )
        XCTAssertEqual(apiService.requests.count, 2)
        let checkRequest = apiService.requests[1]
        XCTAssertEqual(checkRequest.method, .post)
        XCTAssertEqual(checkRequest.path, "/cos/image/check")
        let body = try XCTUnwrap(checkRequest.body)
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: body) as? [String: String],
            ["url": "https://upload.example.com/file"]
        )
    }

    func testUploadImageRejectsUnsafeResult() async {
        let apiService = StorageApiServiceStub(
            responses: [
                .success(Self.storageCredentialPayload()),
                .success(Data(#"{"safe":false}"#.utf8))
            ]
        )
        let service = makeService(
            apiService: apiService,
            storageManager: StorageManagerStub()
        )

        do {
            _ = try await service.uploadImage(
                data: Data("image-data".utf8),
                fileName: "image.png",
                contentType: "image/png",
                safetyCheck: true,
                compression: false
            )
            XCTFail("Expected unsafe image to fail")
        } catch {
            XCTAssertEqual(
                error as? XmaxError,
                XmaxError(
                    code: .unsafeImage,
                    message: "The image did not pass the safety check"
                )
            )
        }
    }

    func testUploadImageFileResizesByPixelAreaAndAppliesExifOrientation() async throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("jpeg")
        try Self.imageData(width: 2_880, height: 1_440, type: .jpeg, orientation: .right).write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let apiService = StorageApiServiceStub(responses: [.success(Self.storageCredentialPayload())])
        let storageManager = StorageManagerStub()
        let service = makeService(apiService: apiService, storageManager: storageManager)

        _ = try await service.uploadImageFile(fileURL: fileURL)

        let upload = try XCTUnwrap(storageManager.uploads.first)
        XCTAssertEqual(upload.contentType, "image/jpeg")
        XCTAssertTrue(upload.objectKey.hasSuffix(".jpg"))
        let jpeg = try Self.uploadedJPEG(upload.source)
        let image = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let pixels = try XCTUnwrap(CGImageSourceCreateImageAtIndex(image, 0, nil))
        XCTAssertEqual(pixels.width, 1_018)
        XCTAssertEqual(pixels.height, 2_036)
        XCTAssertLessThanOrEqual(pixels.width * pixels.height, 1080 * 1920)
        XCTAssertEqual(apiService.requests.map(\.path), ["/cos/sts"])
    }

    func testInvalidCompressedImageFailsBeforeRequestingCredentials() async {
        let apiService = StorageApiServiceStub(responses: [])
        let storageManager = StorageManagerStub()
        let service = makeService(apiService: apiService, storageManager: storageManager)

        do {
            _ = try await service.uploadImage(
                data: Data([1, 2, 3]),
                fileName: "invalid.png",
                contentType: "image/png"
            )
            XCTFail("Expected invalid image data to fail")
        } catch {
            XCTAssertEqual((error as? XmaxError)?.code, .mediaError)
            XCTAssertTrue(apiService.requests.isEmpty)
            XCTAssertTrue(storageManager.uploads.isEmpty)
        }
    }

    func testUploadRejectsInvalidCredentialPayload() async {
        let apiService = StorageApiServiceStub(
            responses: [
                .success(
                    Data(
                        #"""
                        {
                            "bucket": "bucket",
                            "region": "region",
                            "endpoint": "",
                            "prefix": "uploads/",
                            "credentials": { "accessKeyId": "" }
                        }
                        """#.utf8
                    )
                )
            ]
        )
        let storageManager = StorageManagerStub()
        let service = makeService(
            apiService: apiService,
            storageManager: storageManager
        )

        do {
            _ = try await service.uploadVideo(
                data: Data("video-data".utf8),
                fileName: "video.mp4",
                contentType: "video/mp4"
            )
            XCTFail("Expected invalid credential payload to fail")
        } catch {
            XCTAssertEqual(
                error as? XmaxError,
                XmaxError(
                    code: .apiError,
                    message: "Invalid storage credential payload"
                )
            )
            XCTAssertTrue(storageManager.uploads.isEmpty)
        }
    }

    func testUploadVideoFileInfersContentType() async throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("MOV")
        try Data("video-data".utf8).write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let apiService = StorageApiServiceStub(
            responses: [.success(Self.storageCredentialPayload())]
        )
        let storageManager = StorageManagerStub()
        let service = makeService(
            apiService: apiService,
            storageManager: storageManager
        )

        _ = try await service.uploadVideoFile(fileURL: fileURL)

        let upload = try XCTUnwrap(storageManager.uploads.first)
        XCTAssertEqual(upload.source, .file(fileURL))
        XCTAssertEqual(upload.contentType, "video/quicktime")
    }

    func testUploadValidatesInputBeforeRequestingCredential() async {
        let apiService = StorageApiServiceStub(responses: [])
        let storageManager = StorageManagerStub()
        let service = makeService(
            apiService: apiService,
            storageManager: storageManager
        )

        do {
            _ = try await service.uploadImage(
                data: Data(),
                fileName: "image.png",
                contentType: "image/png"
            )
            XCTFail("Expected empty image data to fail")
        } catch {
            XCTAssertEqual(
                error as? XmaxError,
                XmaxError(
                    code: .invalidConfiguration,
                    message: "Image data cannot be empty"
                )
            )
            XCTAssertTrue(apiService.requests.isEmpty)
            XCTAssertTrue(storageManager.uploads.isEmpty)
        }
    }

    func testUploadFileRejectsUnknownExtensionBeforeCredentialRequest() async throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("unknown")
        try Data("value".utf8).write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let apiService = StorageApiServiceStub(responses: [])
        let service = makeService(
            apiService: apiService,
            storageManager: StorageManagerStub()
        )

        do {
            _ = try await service.uploadImageFile(fileURL: fileURL)
            XCTFail("Expected content type inference to fail")
        } catch {
            XCTAssertEqual(
                error as? XmaxError,
                XmaxError(
                    code: .invalidConfiguration,
                    message: "Unable to infer image content type from file extension"
                )
            )
            XCTAssertTrue(apiService.requests.isEmpty)
        }
    }

    func testDownloadDelegatesValidatedURLsAndProgress() async throws {
        let apiService = StorageApiServiceStub(responses: [])
        let storageManager = StorageManagerStub()
        let service = makeService(
            apiService: apiService,
            storageManager: storageManager
        )
        let remoteURL = URL(string: "https://example.com/video.mp4")!
        let destinationURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("video.mp4")
        let progress: StorageProgressListener = { _, _ in }

        let result = try await service.downloadVideo(
            remoteURL: remoteURL,
            destinationURL: destinationURL,
            progress: progress
        )

        XCTAssertEqual(
            storageManager.downloads,
            [
                StorageDownloadRecord(
                    remoteURL: remoteURL,
                    destinationURL: destinationURL,
                    hasProgress: true
                )
            ]
        )
        XCTAssertEqual(result.fileURL, destinationURL)
    }
}

private extension StorageServiceTests {
    static func imageData(
        width: Int,
        height: Int,
        type: UTType,
        orientation: CGImagePropertyOrientation = .up
    ) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        let properties = [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary
        CGImageDestinationAddImage(destination, image, properties)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    static func uploadedJPEG(_ source: StorageUploadSource) throws -> Data {
        let data: Data? = if case .data(let bytes) = source { bytes } else { nil }
        let jpeg = try XCTUnwrap(data)
        let image = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(image) as String?, UTType.jpeg.identifier)
        return jpeg
    }

    static func storageCredentialPayload() -> Data {
        Data(
            #"""
            {
                "bucket": " bucket-1250000000 ",
                "region": " ap-shanghai ",
                "endpoint": " ",
                "prefix": " uploads/ ",
                "credentials": {
                    "accessKeyId": " access-key ",
                    "secretAccessKey": " secret-key ",
                    "sessionToken": " session-token "
                }
            }
            """#.utf8
        )
    }

    func makeService(
        apiService: StorageApiServiceStub,
        storageManager: StorageManagerStub
    ) -> StorageService {
        StorageService(
            apiService: apiService,
            storageManager: storageManager,
            dateGenerator: { Date(timeIntervalSince1970: 1_700_000_000) },
            identifierGenerator: { "fixed-id" }
        )
    }
}

private struct StorageApiRequest: Equatable, Sendable {
    let method: ApiMethod
    let path: String
    let body: Data?
}

private final class StorageApiServiceStub: ApiServicing, @unchecked Sendable {

    // 并发状态
    private let lock = NSLock()
    private var storedResponses: [Result<Data, XmaxError>]
    private var storedRequests: [StorageApiRequest] = []

    init(responses: [Result<Data, XmaxError>]) {
        storedResponses = responses
    }

    var requests: [StorageApiRequest] {
        lock.withLock { storedRequests }
    }

    func request<Response: Decodable & Sendable>(
        _ method: ApiMethod,
        path: String,
        body: Data?,
        as responseType: Response.Type
    ) async throws -> Response {
        let result: Result<Data, XmaxError> = try lock.withLock {
            storedRequests.append(
                StorageApiRequest(method: method, path: path, body: body)
            )
            guard !storedResponses.isEmpty else {
                throw XmaxError(
                    code: .internalError,
                    message: "Missing test API response"
                )
            }
            return storedResponses.removeFirst()
        }
        return try JSONDecoder().decode(responseType, from: result.get())
    }
}

private struct StorageUploadRecord: Equatable, Sendable {
    let source: StorageUploadSource
    let objectKey: String
    let contentType: String
    let configuration: StorageConfiguration
    let hasProgress: Bool
}

private struct StorageDownloadRecord: Equatable, Sendable {
    let remoteURL: URL
    let destinationURL: URL
    let hasProgress: Bool
}

private final class StorageManagerStub: StorageManaging, @unchecked Sendable {

    // 并发状态
    private let lock = NSLock()
    private var storedUploads: [StorageUploadRecord] = []
    private var storedDownloads: [StorageDownloadRecord] = []

    var uploads: [StorageUploadRecord] {
        lock.withLock { storedUploads }
    }

    var downloads: [StorageDownloadRecord] {
        lock.withLock { storedDownloads }
    }

    func upload(
        source: StorageUploadSource,
        objectKey: String,
        contentType: String,
        configuration: StorageConfiguration,
        progress: StorageProgressListener?
    ) async throws -> StoredFile {
        lock.withLock {
            storedUploads.append(
                StorageUploadRecord(
                    source: source,
                    objectKey: objectKey,
                    contentType: contentType,
                    configuration: configuration,
                    hasProgress: progress != nil
                )
            )
        }
        return StoredFile(
            url: URL(string: "https://upload.example.com/file")!,
            objectKey: objectKey,
            etag: "etag"
        )
    }

    func download(
        remoteURL: URL,
        destinationURL: URL,
        progress: StorageProgressListener?
    ) async throws -> DownloadedFile {
        lock.withLock {
            storedDownloads.append(
                StorageDownloadRecord(
                    remoteURL: remoteURL,
                    destinationURL: destinationURL,
                    hasProgress: progress != nil
                )
            )
        }
        return DownloadedFile(fileURL: destinationURL, byteCount: 100)
    }
}
