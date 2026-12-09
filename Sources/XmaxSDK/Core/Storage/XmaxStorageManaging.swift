//
//  XmaxStorageManaging.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import Foundation

/// An interface for uploading and downloading media files.
///
/// Image uploads apply EXIF orientation to the pixels. By default, compression scales images
/// above 1080 × 1920 pixels of area proportionally and encodes JPEG at quality 0.90.
/// JPEG encoding composites transparency onto white. With compression disabled, orientation
/// correction uses the original format and resolution. Correction requires system encoding support
/// for that format. Set `safetyCheck` to verify the upload.
public protocol XmaxStorageManaging: Sendable {

    /// Uploads encoded image data.
    ///
    /// - Parameters:
    ///   - data: The encoded image file data.
    ///   - fileName: The filename, including its extension.
    ///   - contentType: The image MIME type, such as `image/png`.
    ///   - safetyCheck: Whether to verify image content after upload.
    ///   - compression: Whether to resize and encode as JPEG.
    ///   - progress: The transfer progress handler, or `nil` to omit it.
    /// - Returns: The uploaded URL, object key, and available entity tag.
    func uploadImage(
        _ data: Data,
        fileName: String,
        contentType: String,
        safetyCheck: Bool,
        compression: Bool,
        progress: XmaxStorageProgressHandler?
    ) async throws -> XmaxUploadedFile

    /// Uploads a local image file.
    ///
    /// - Parameters:
    ///   - fileURL: The URL of a readable local image file.
    ///   - contentType: The image MIME type, or `nil` to infer it from the filename.
    ///   - safetyCheck: Whether to verify image content after upload.
    ///   - compression: Whether to resize and encode as JPEG.
    ///   - progress: The transfer progress handler, or `nil` to omit it.
    /// - Returns: The uploaded URL, object key, and available entity tag.
    func uploadImage(
        at fileURL: URL,
        contentType: String?,
        safetyCheck: Bool,
        compression: Bool,
        progress: XmaxStorageProgressHandler?
    ) async throws -> XmaxUploadedFile

    /// Uploads encoded video data.
    ///
    /// - Parameters:
    ///   - data: The encoded video file data.
    ///   - fileName: The filename, including its extension.
    ///   - contentType: The file's MIME type, such as `video/mp4`.
    ///   - progress: The transfer progress handler, or `nil` to omit progress notifications.
    ///
    /// - Returns: The remote file URL, object key, and entity tag, if available.
    ///
    /// - Throws: An error if input validation, credential retrieval, or the upload fails.
    func uploadVideo(
        _ data: Data,
        fileName: String,
        contentType: String,
        progress: XmaxStorageProgressHandler?
    ) async throws -> XmaxUploadedFile

    /// Uploads a local video file.
    ///
    /// - Parameters:
    ///   - fileURL: The URL of a readable local video file.
    ///   - contentType: The file's MIME type, or `nil` to infer it from the filename.
    ///   - progress: The transfer progress handler, or `nil` to omit progress notifications.
    ///
    /// - Returns: The remote file URL, object key, and entity tag, if available.
    ///
    /// - Throws: An error if input validation, credential retrieval, or the upload fails.
    func uploadVideo(
        at fileURL: URL,
        contentType: String?,
        progress: XmaxStorageProgressHandler?
    ) async throws -> XmaxUploadedFile

    /// Downloads an image to the specified local file.
    ///
    /// - Parameters:
    ///   - remoteURL: The URL of the remote image.
    ///   - destinationURL: The local URL at which to save the downloaded file.
    ///   - progress: The transfer progress handler, or `nil` to omit progress notifications.
    ///
    /// - Returns: The local file URL and the number of bytes downloaded.
    ///
    /// - Throws: An error if a URL is invalid, the file cannot be written, or the download fails.
    func downloadImage(
        from remoteURL: URL,
        to destinationURL: URL,
        progress: XmaxStorageProgressHandler?
    ) async throws -> XmaxDownloadedFile

    /// Downloads a video to the specified local file.
    ///
    /// - Parameters:
    ///   - remoteURL: The URL of the remote video.
    ///   - destinationURL: The local URL at which to save the downloaded file.
    ///   - progress: The transfer progress handler, or `nil` to omit progress notifications.
    ///
    /// - Returns: The local file URL and the number of bytes downloaded.
    ///
    /// - Throws: An error if a URL is invalid, the file cannot be written, or the download fails.
    func downloadVideo(
        from remoteURL: URL,
        to destinationURL: URL,
        progress: XmaxStorageProgressHandler?
    ) async throws -> XmaxDownloadedFile
}

public extension XmaxStorageManaging {

    /// Uploads encoded image data, compressing to JPEG by default.
    func uploadImage(
        _ data: Data,
        fileName: String,
        contentType: String,
        safetyCheck: Bool = false,
        compression: Bool = true
    ) async throws -> XmaxUploadedFile {
        try await uploadImage(
            data,
            fileName: fileName,
            contentType: contentType,
            safetyCheck: safetyCheck,
            compression: compression,
            progress: nil
        )
    }

    /// Uploads encoded image data with JPEG compression and transfer progress.
    func uploadImage(
        _ data: Data,
        fileName: String,
        contentType: String,
        safetyCheck: Bool = false,
        progress: XmaxStorageProgressHandler?
    ) async throws -> XmaxUploadedFile {
        try await uploadImage(
            data,
            fileName: fileName,
            contentType: contentType,
            safetyCheck: safetyCheck,
            compression: true,
            progress: progress
        )
    }

    /// Uploads encoded image data with optional JPEG compression and transfer progress.
    func uploadImage(
        _ data: Data,
        fileName: String,
        contentType: String,
        compression: Bool,
        progress: XmaxStorageProgressHandler?
    ) async throws -> XmaxUploadedFile {
        try await uploadImage(
            data,
            fileName: fileName,
            contentType: contentType,
            safetyCheck: false,
            compression: compression,
            progress: progress
        )
    }

    /// Uploads a local image file, compressing to JPEG by default.
    func uploadImage(
        at fileURL: URL,
        contentType: String? = nil,
        safetyCheck: Bool = false,
        compression: Bool = true
    ) async throws -> XmaxUploadedFile {
        try await uploadImage(
            at: fileURL,
            contentType: contentType,
            safetyCheck: safetyCheck,
            compression: compression,
            progress: nil
        )
    }

    /// Uploads a local image file with progress, inferring its MIME type from its name.
    func uploadImage(
        at fileURL: URL,
        safetyCheck: Bool = false,
        compression: Bool = true,
        progress: XmaxStorageProgressHandler?
    ) async throws -> XmaxUploadedFile {
        try await uploadImage(
            at: fileURL,
            contentType: nil,
            safetyCheck: safetyCheck,
            compression: compression,
            progress: progress
        )
    }

    /// Uploads a local image file with JPEG compression and transfer progress.
    func uploadImage(
        at fileURL: URL,
        contentType: String?,
        safetyCheck: Bool = false,
        progress: XmaxStorageProgressHandler?
    ) async throws -> XmaxUploadedFile {
        try await uploadImage(
            at: fileURL,
            contentType: contentType,
            safetyCheck: safetyCheck,
            compression: true,
            progress: progress
        )
    }

    /// Uploads a local image file with optional JPEG compression and transfer progress.
    func uploadImage(
        at fileURL: URL,
        contentType: String?,
        compression: Bool,
        progress: XmaxStorageProgressHandler?
    ) async throws -> XmaxUploadedFile {
        try await uploadImage(
            at: fileURL,
            contentType: contentType,
            safetyCheck: false,
            compression: compression,
            progress: progress
        )
    }

    /// Uploads an image from a local filesystem path.
    func uploadImage(
        filePath: String,
        contentType: String? = nil,
        safetyCheck: Bool = false,
        compression: Bool = true,
        progress: XmaxStorageProgressHandler? = nil
    ) async throws -> XmaxUploadedFile {
        try await uploadImage(
            at: localFileURL(filePath),
            contentType: contentType,
            safetyCheck: safetyCheck,
            compression: compression,
            progress: progress
        )
    }

    /// Uploads encoded video data.
    ///
    /// - Parameters:
    ///   - data: The encoded video file data.
    ///   - fileName: The filename, including its extension.
    ///   - contentType: The file's MIME type, such as `video/mp4`.
    ///
    /// - Returns: The remote file URL, object key, and entity tag, if available.
    ///
    /// - Throws: An error if input validation, credential retrieval, or the upload fails.
    func uploadVideo(
        _ data: Data,
        fileName: String,
        contentType: String
    ) async throws -> XmaxUploadedFile {
        try await uploadVideo(
            data,
            fileName: fileName,
            contentType: contentType,
            progress: nil
        )
    }

    /// Uploads a local video file.
    ///
    /// - Parameters:
    ///   - fileURL: The URL of a readable local video file.
    ///   - contentType: The file's MIME type, or `nil` to infer it from the filename.
    ///
    /// - Returns: The remote file URL, object key, and entity tag, if available.
    ///
    /// - Throws: An error if input validation, credential retrieval, or the upload fails.
    func uploadVideo(
        at fileURL: URL,
        contentType: String? = nil
    ) async throws -> XmaxUploadedFile {
        try await uploadVideo(
            at: fileURL,
            contentType: contentType,
            progress: nil
        )
    }

    /// Uploads a local video file with progress, inferring its MIME type from its name.
    func uploadVideo(
        at fileURL: URL,
        progress: XmaxStorageProgressHandler?
    ) async throws -> XmaxUploadedFile {
        try await uploadVideo(
            at: fileURL,
            contentType: nil,
            progress: progress
        )
    }

    /// Uploads a video from a local filesystem path.
    func uploadVideo(
        filePath: String,
        contentType: String? = nil,
        progress: XmaxStorageProgressHandler? = nil
    ) async throws -> XmaxUploadedFile {
        try await uploadVideo(
            at: localFileURL(filePath),
            contentType: contentType,
            progress: progress
        )
    }

    /// Downloads an image to a local file.
    ///
    /// - Parameters:
    ///   - remoteURL: The URL of the remote image.
    ///   - destinationURL: The local URL at which to save the downloaded file.
    ///
    /// - Returns: The local file URL and the number of bytes downloaded.
    ///
    /// - Throws: An error if a URL is invalid, the file cannot be written, or the download fails.
    func downloadImage(
        from remoteURL: URL,
        to destinationURL: URL
    ) async throws -> XmaxDownloadedFile {
        try await downloadImage(
            from: remoteURL,
            to: destinationURL,
            progress: nil
        )
    }

    /// Downloads an image from an HTTP or HTTPS URL to a local filesystem path.
    func downloadImage(
        remoteURL: String,
        destinationPath: String,
        progress: XmaxStorageProgressHandler? = nil
    ) async throws -> XmaxDownloadedFile {
        try await downloadImage(
            from: downloadURL(remoteURL),
            to: localFileURL(destinationPath),
            progress: progress
        )
    }

    /// Downloads a video to a local file.
    ///
    /// - Parameters:
    ///   - remoteURL: The URL of the remote video.
    ///   - destinationURL: The local URL at which to save the downloaded file.
    ///
    /// - Returns: The local file URL and the number of bytes downloaded.
    ///
    /// - Throws: An error if a URL is invalid, the file cannot be written, or the download fails.
    func downloadVideo(
        from remoteURL: URL,
        to destinationURL: URL
    ) async throws -> XmaxDownloadedFile {
        try await downloadVideo(
            from: remoteURL,
            to: destinationURL,
            progress: nil
        )
    }

    /// Downloads a video from an HTTP or HTTPS URL to a local filesystem path.
    func downloadVideo(
        remoteURL: String,
        destinationPath: String,
        progress: XmaxStorageProgressHandler? = nil
    ) async throws -> XmaxDownloadedFile {
        try await downloadVideo(
            from: downloadURL(remoteURL),
            to: localFileURL(destinationPath),
            progress: progress
        )
    }
}

private extension XmaxStorageManaging {

    /// Converts a nonblank filesystem path to a local file URL.
    func localFileURL(
        _ path: String
    ) throws -> URL {
        guard !path.allSatisfy(\.isWhitespace) else {
            throw XmaxError(
                code: .invalidConfiguration,
                message: "Storage file path cannot be blank"
            )
        }
        return URL(fileURLWithPath: path)
    }

    /// Parses a download URL for validation by the transfer service.
    func downloadURL(
        _ value: String
    ) throws -> URL {
        guard let url = URL(string: value) else {
            throw XmaxError(
                code: .invalidConfiguration,
                message: "Invalid download URL"
            )
        }
        return url
    }
}
