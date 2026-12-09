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
        let (width, height, _) = try Self.imageMetadata(Self.imageProperties(source))
        let image = try Self.decodeThumbnail(source, maximumPixelSize: max(width, height))
        return CoreGraphicsDecodedImage(image: image)
    }

    /// Applies EXIF orientation at full resolution using the image's original format.
    ///
    /// - Returns: Corrected image data, or `nil` when the source needs no orientation correction.
    /// - Throws: An error if the source cannot be decoded or written in its original format.
    func encodeWithCorrectedOrientation(
        _ source: CGImageSource
    ) throws -> Data? {
        let frames = (0..<CGImageSourceGetCount(source)).map { Self.imageProperties(source, at: $0) }
        let needsCorrection = frames.contains { (2...8).contains(Self.imageOrientation($0)) }
        guard needsCorrection else { return nil }
        guard let sourceType = CGImageSourceGetType(source) else {
            throw Self.processingError("Failed to determine the original image format")
        }

        return try Self.encode(
            type: sourceType,
            imageCount: frames.count
        ) { destination in
            if frames.count > 1, let properties = CGImageSourceCopyProperties(source, nil) {
                CGImageDestinationSetProperties(destination, properties)
            }
            for (index, properties) in frames.enumerated() {
                try Task.checkCancellation()
                let (width, height, _) = try Self.imageMetadata(properties)
                let image = try Self.decodeThumbnail(
                    source,
                    maximumPixelSize: max(width, height),
                    index: index
                )
                CGImageDestinationAddImage(
                    destination,
                    image,
                    Self.correctedImageProperties(properties, image: image)
                )
            }
        }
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
        let (width, height, orientation) = try Self.imageMetadata(Self.imageProperties(source))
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
        return try Self.encode(type: UTType.jpeg.identifier as CFString) { destination in
            CGImageDestinationAddImage(
                destination,
                opaqueImage,
                [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
            )
        }
    }

    /// Reads the properties attached to an image in the source.
    private static func imageProperties(
        _ source: CGImageSource,
        at index: Int = 0
    ) -> [CFString: Any] {
        guard index < CGImageSourceGetCount(source) else { return [:] }
        return CGImageSourceCopyPropertiesAtIndex(
            source,
            index,
            nil
        ) as? [CFString: Any] ?? [:]
    }

    /// Returns the encoded pixel dimensions and EXIF orientation.
    private static func imageMetadata(
        _ properties: [CFString: Any]
    ) throws -> (Int, Int, Int) {
        guard let rawWidth = properties[kCGImagePropertyPixelWidth] as? NSNumber,
            let rawHeight = properties[kCGImagePropertyPixelHeight] as? NSNumber,
            rawWidth.intValue > 0, rawHeight.intValue > 0
        else {
            throw Self.processingError("Failed to read image metadata")
        }

        return (rawWidth.intValue, rawHeight.intValue, imageOrientation(properties))
    }

    /// Returns the EXIF orientation, defaulting to upright.
    private static func imageOrientation(
        _ properties: [CFString: Any]
    ) -> Int {
        (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    }

    /// Decodes an image with its orientation applied and its maximum dimension bounded.
    private static func decodeThumbnail(
        _ source: CGImageSource,
        maximumPixelSize: Int,
        index: Int = 0
    ) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard maximumPixelSize > 0,
            let image = CGImageSourceCreateThumbnailAtIndex(
                source,
                index,
                options as CFDictionary
            )
        else {
            throw Self.processingError("Failed to decode image")
        }

        return image
    }

    /// Updates the frame's dimensions and orientation tags to describe the corrected pixels.
    private static func correctedImageProperties(
        _ properties: [CFString: Any],
        image: CGImage
    ) -> CFDictionary {
        var corrected = properties
        corrected[kCGImagePropertyOrientation] = CGImagePropertyOrientation.up.rawValue
        corrected[kCGImagePropertyPixelWidth] = image.width
        corrected[kCGImagePropertyPixelHeight] = image.height
        corrected[kCGImageDestinationLossyCompressionQuality] = 1.0

        if var tiff = corrected[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = CGImagePropertyOrientation.up.rawValue
            corrected[kCGImagePropertyTIFFDictionary] = tiff
        }
        if var exif = corrected[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = image.width
            exif[kCGImagePropertyExifPixelYDimension] = image.height
            corrected[kCGImagePropertyExifDictionary] = exif
        }
        return corrected as CFDictionary
    }

    /// Writes the supplied images in the requested format.
    private static func encode(
        type: CFString,
        imageCount: Int = 1,
        addImages: (CGImageDestination) throws -> Void
    ) throws -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type,
            imageCount,
            nil
        ) else {
            throw Self.processingError("Cannot write image format \(type)")
        }
        try addImages(destination)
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
