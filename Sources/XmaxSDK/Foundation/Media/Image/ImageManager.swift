//
//  ImageManager.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Decodes and encodes images with their orientation applied.
final class ImageManager: ImageManaging, Sendable {

    /// Decodes image data and applies its orientation.
    ///
    /// - Parameter data: Encoded image data, such as JPEG or PNG.
    ///
    /// - Returns: The orientation-corrected decoded image.
    ///
    /// - Throws: An error if data is empty, unsupported, or cannot be decoded.
    func decode(
        _ data: Data
    ) throws -> any DecodedImage {
        guard !data.isEmpty,
            let source = CGImageSourceCreateWithData(
                data as CFData,
                nil
            )
        else {
            throw Self.processingError("Failed to create image source from data")
        }
        let (width, height, _) = try Self.imageMetadata(source)
        let image = try Self.decodeThumbnail(source, maximumPixelSize: max(width, height))
        return CoreGraphicsDecodedImage(image: image)
    }

    /// Encodes a full-resolution PNG when the image needs EXIF orientation correction.
    ///
    /// - Returns: The corrected PNG data, or `nil` when orientation metadata is unavailable or upright.
    func encodePNGWithCorrectedOrientation(
        _ source: CGImageSource
    ) throws -> Data? {
        guard let (width, height, orientation) = try? Self.imageMetadata(source),
            (2...8).contains(orientation)
        else { return nil }

        let image = try Self.decodeThumbnail(
            source,
            maximumPixelSize: max(width, height)
        )
        return try Self.encode(
            image,
            type: .png
        )
    }

    /// Encodes the first image as an orientation-corrected JPEG within a pixel area limit.
    ///
    /// - Parameters:
    ///   - source: The encoded image source.
    ///   - maximumPixels: The maximum product of the output width and height.
    ///   - quality: The JPEG encoder quality from zero to one.
    /// - Returns: The encoded JPEG data.
    /// - Throws: A media error if decoding, resizing, or encoding fails.
    func encodeJPEG(
        _ source: CGImageSource,
        maximumPixels: Int,
        quality: Double
    ) throws -> Data {
        let (width, height, orientation) = try Self.imageMetadata(source)
        let scale = min(1, sqrt(Double(maximumPixels) / (Double(width) * Double(height))))
        let targetWidth = max(1, min(maximumPixels, Int(Double(width) * scale)))
        let targetHeight = max(1, min(maximumPixels / targetWidth, Int(Double(height) * scale)))
        let swapsDimensions = (5...8).contains(orientation)
        let outputWidth = swapsDimensions ? targetHeight : targetWidth
        let outputHeight = swapsDimensions ? targetWidth : targetHeight
        let image = try Self.decodeThumbnail(source, maximumPixelSize: max(outputWidth, outputHeight))

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil,
                width: outputWidth,
                height: outputHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        else {
            throw Self.processingError("Failed to create the upload image buffer")
        }

        let bounds = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(bounds)
        context.interpolationQuality = .high
        context.draw(image, in: bounds)

        guard let opaqueImage = context.makeImage() else {
            throw Self.processingError("Failed to create the upload image")
        }
        return try Self.encode(
            opaqueImage,
            type: .jpeg,
            properties: [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        )
    }

    /// Reads the encoded pixel dimensions and EXIF orientation of the first image.
    private static func imageMetadata(_ source: CGImageSource) throws -> (Int, Int, Int) {
        guard CGImageSourceGetCount(source) > 0,
            let properties = CGImageSourceCopyPropertiesAtIndex(
                source,
                0,
                nil
            ) as? [CFString: Any],
            let rawWidth = properties[
                kCGImagePropertyPixelWidth
            ] as? NSNumber,
            let rawHeight = properties[
                kCGImagePropertyPixelHeight
            ] as? NSNumber,
            rawWidth.intValue > 0, rawHeight.intValue > 0
        else {
            throw Self.processingError("Failed to read image metadata")
        }

        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return (rawWidth.intValue, rawHeight.intValue, orientation)
    }

    /// Decodes the first image with its orientation applied and its maximum dimension bounded.
    private static func decodeThumbnail(_ source: CGImageSource, maximumPixelSize: Int) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard maximumPixelSize > 0,
            let image = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                options as CFDictionary
            )
        else {
            throw Self.processingError("Failed to decode image")
        }

        return image
    }

    /// Encodes a bitmap using the requested ImageIO format and options.
    private static func encode(
        _ image: CGImage,
        type: UTType,
        properties: CFDictionary? = nil
    ) throws -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type.identifier as CFString,
            1,
            nil
        ) else {
            throw Self.processingError("Failed to create the upload image encoder")
        }
        CGImageDestinationAddImage(
            destination,
            image,
            properties
        )
        guard CGImageDestinationFinalize(destination) else {
            throw Self.processingError("Failed to encode the upload image")
        }
        return output as Data
    }

    /// Creates an image processing error.
    ///
    /// - Parameter message: The image processing failure description.
    ///
    /// - Returns: An SDK media error.
    private static func processingError(
        _ message: String
    ) -> XmaxError {
        XmaxError(
            code: .mediaError,
            message: message
        )
    }
}
