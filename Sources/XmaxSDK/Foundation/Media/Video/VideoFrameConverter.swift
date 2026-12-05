//
//  VideoFrameConverter.swift
//  XmaxSDK
//
//  Author: 翁跃庭 (Yueting Weng)
//  GitHub: https://github.com/Xmax-AI/XmaxSDK-iOS
//
//  Copyright (c) 2026 XMAX.AI PTE. LTD.
//

import Accelerate
import CoreVideo
import Foundation

/// Processes camera, decoder, and external pixel buffers to resolved media dimensions.
enum VideoFrameConverter {

    /// Center-crops, scales, and rotates pixels to the requested display dimensions.
    ///
    /// - Parameters:
    ///   - pixelBuffer: The source NV12 or BGRA buffer.
    ///   - outputWidth: The positive, even output width, in pixels.
    ///   - outputHeight: The positive, even output height, in pixels.
    ///   - rotation: The display rotation applied after scaling.
    ///   - timestampUs: The output timestamp, in microseconds.
    ///
    /// - Returns: An independently owned frame retaining the input pixel format, with rotation
    ///   applied to pixels.
    ///
    /// - Throws: An error if the format, planes, or dimensions are invalid or conversion fails.
    static func convert(
        pixelBuffer: CVPixelBuffer,
        outputWidth: Int,
        outputHeight: Int,
        rotation: VideoRotation,
        timestampUs: Int64
    ) throws -> VideoFrame {
        let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
        if pixelFormat == kCVPixelFormatType_32BGRA {
            return try convertBGRA(
                pixelBuffer,
                outputWidth: outputWidth,
                outputHeight: outputHeight,
                rotation: rotation,
                timestampUs: timestampUs
            )
        }

        let isNV12 =
            pixelFormat
            == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            || pixelFormat
                == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        guard isNV12,
            CVPixelBufferGetPlaneCount(pixelBuffer) == 2
        else {
            throw mediaError("Video decoder returned a non-NV12 frame")
        }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0,
            height > 0,
            width.isMultiple(of: 2),
            height.isMultiple(of: 2),
            outputWidth > 0,
            outputHeight > 0,
            outputWidth.isMultiple(of: 2),
            outputHeight.isMultiple(of: 2),
            CVPixelBufferGetWidthOfPlane(
                pixelBuffer,
                0
            ) >= width,
            CVPixelBufferGetHeightOfPlane(
                pixelBuffer,
                0
            ) >= height,
            CVPixelBufferGetWidthOfPlane(
                pixelBuffer,
                1
            ) >= width / 2,
            CVPixelBufferGetHeightOfPlane(
                pixelBuffer,
                1
            ) >= height / 2
        else {
            throw mediaError("Decoded NV12 video dimensions are invalid")
        }

        let lockStatus = CVPixelBufferLockBaseAddress(
            pixelBuffer,
            .readOnly
        )
        guard lockStatus == kCVReturnSuccess else {
            throw mediaError("Failed to lock decoded NV12 video data")
        }
        defer {
            CVPixelBufferUnlockBaseAddress(
                pixelBuffer,
                .readOnly
            )
        }

        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(
            pixelBuffer,
            0
        )
        let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(
            pixelBuffer,
            1
        )
        guard lumaStride >= width,
            chromaStride >= width,
            let lumaBaseAddress = CVPixelBufferGetBaseAddressOfPlane(
                pixelBuffer,
                0
            ),
            let chromaBaseAddress = CVPixelBufferGetBaseAddressOfPlane(
                pixelBuffer,
                1
            )
        else {
            throw mediaError("Decoded NV12 video plane layout is invalid")
        }

        let scaledDimensions = scaledDimensions(
            outputWidth: outputWidth,
            outputHeight: outputHeight,
            rotation: rotation
        )
        let crop = centerCrop(
            sourceWidth: width,
            sourceHeight: height,
            targetWidth: scaledDimensions.width,
            targetHeight: scaledDimensions.height
        )

        let scaledData = try scale(
            lumaBaseAddress: lumaBaseAddress,
            lumaStride: lumaStride,
            chromaBaseAddress: chromaBaseAddress,
            chromaStride: chromaStride,
            crop: crop,
            outputWidth: scaledDimensions.width,
            outputHeight: scaledDimensions.height
        )

        let data = try rotate(
            scaledData,
            sourceWidth: scaledDimensions.width,
            sourceHeight: scaledDimensions.height,
            rotation: rotation
        )
        let lumaLength = outputWidth * outputHeight

        return try VideoFrame(
            format: VideoFormat(
                width: outputWidth,
                height: outputHeight,
                pixelFormat: .nv12
            ),
            timestampUs: timestampUs,
            planes: [
                VideoFramePlane(
                    data: data,
                    stride: outputWidth,
                    byteLength: lumaLength
                ),
                VideoFramePlane(
                    data: data,
                    stride: outputWidth,
                    byteOffset: lumaLength,
                    byteLength: lumaLength / 2
                )
            ],
            rotation: .rotation0
        )
    }

    /// Reflects the final camera image horizontally, keeping each NV12 chroma pair together.
    static func mirrorNV12(_ frame: VideoFrame) throws -> VideoFrame {
        let width = frame.format.width
        let height = frame.format.height
        guard frame.format.pixelFormat == .nv12, frame.planes.count == 2 else {
            throw mediaError("Camera mirroring requires two NV12 planes")
        }
        let lumaLength = width * height
        var mirrored = Data(count: lumaLength + lumaLength / 2)
        try mirrored.withUnsafeMutableBytes { output in
            guard let target = output.baseAddress else { throw mediaError("Failed to allocate mirrored pixels") }
            for (index, plane) in frame.planes.enumerated() {
                let isLuma = index == 0
                let rows = isLuma ? height : height / 2
                let columns = isLuma ? width : width / 2
                guard plane.stride >= width, rows > 0, plane.byteLength >= width,
                    rows - 1 <= (plane.byteLength - width) / plane.stride
                else {
                    throw mediaError("Camera mirroring received an invalid NV12 plane")
                }
                try plane.data.withUnsafeBytes { bytes in
                    guard let source = bytes.baseAddress else { throw mediaError("Camera frame has no pixels") }
                    var input = vImage_Buffer(
                        data: UnsafeMutableRawPointer(mutating: source.advanced(by: plane.byteOffset)),
                        height: vImagePixelCount(rows), width: vImagePixelCount(columns), rowBytes: plane.stride
                    )
                    var output = vImage_Buffer(
                        data: target.advanced(by: isLuma ? 0 : lumaLength),
                        height: vImagePixelCount(rows), width: vImagePixelCount(columns), rowBytes: width
                    )
                    let flags = vImage_Flags(kvImageNoFlags)
                    let status = isLuma
                        ? vImageHorizontalReflect_Planar8(&input, &output, flags)
                        : vImageHorizontalReflect_Planar16U(&input, &output, flags)
                    guard status == kvImageNoError else { throw mediaError("Failed to mirror camera pixels") }
                }
            }
        }
        return try VideoFrame(
            format: frame.format, timestampUs: frame.timestampUs,
            planes: [
                VideoFramePlane(data: mirrored, stride: width, byteLength: lumaLength),
                VideoFramePlane(data: mirrored, stride: width, byteOffset: lumaLength)
            ],
            rotation: frame.rotation
        )
    }

    /// Creates a cropped and scaled frame from BGRA pixels.
    ///
    /// - Parameters:
    ///   - pixelBuffer: The BGRA pixel buffer.
    ///   - outputWidth: The final display width.
    ///   - outputHeight: The final display height.
    ///   - rotation: The rotation applied after scaling.
    ///   - timestampUs: The monotonic timestamp, in microseconds.
    ///
    /// - Returns: A frame owning the processed BGRA pixels.
    ///
    /// - Throws: An error if dimensions or buffer layout are invalid or pixel processing fails.
    private static func convertBGRA(
        _ pixelBuffer: CVPixelBuffer,
        outputWidth: Int,
        outputHeight: Int,
        rotation: VideoRotation,
        timestampUs: Int64
    ) throws -> VideoFrame {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let (sourceRowBytes, sourceOverflow) = width.multipliedReportingOverflow(by: 4)
        let (outputPixels, pixelOverflow) = outputWidth.multipliedReportingOverflow(
            by: outputHeight
        )
        let (byteCount, byteOverflow) = outputPixels.multipliedReportingOverflow(by: 4)
        guard width > 0, height > 0, outputWidth > 0, outputHeight > 0,
            outputWidth.isMultiple(of: 2), outputHeight.isMultiple(of: 2),
            !sourceOverflow, !pixelOverflow, !byteOverflow,
            CVPixelBufferGetBytesPerRow(pixelBuffer) >= sourceRowBytes,
            CVPixelBufferLockBaseAddress(
                pixelBuffer,
                .readOnly
            ) == kCVReturnSuccess
        else {
            throw mediaError("Invalid BGRA video dimensions or buffer layout")
        }
        defer {
            CVPixelBufferUnlockBaseAddress(
                pixelBuffer,
                .readOnly
            )
        }

        guard let source = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            throw mediaError("BGRA video pixels are unavailable")
        }

        let dimensions = scaledDimensions(
            outputWidth: outputWidth,
            outputHeight: outputHeight,
            rotation: rotation
        )
        let crop = centerCrop(
            sourceWidth: width,
            sourceHeight: height,
            targetWidth: dimensions.width,
            targetHeight: dimensions.height
        )
        let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let start = source.advanced(by: crop.y * stride + crop.x * 4)
        var data = Data(count: byteCount)

        try data.withUnsafeMutableBytes { bytes in
            guard let destination = bytes.baseAddress else {
                throw mediaError("Failed to allocate BGRA video data")
            }

            let rowBytes = dimensions.width * 4
            if crop.width == dimensions.width, crop.height == dimensions.height {
                for row in 0..<dimensions.height {
                    memcpy(
                        destination.advanced(by: row * rowBytes),
                        start.advanced(by: row * stride),
                        rowBytes
                    )
                }
                return
            }

            var input = vImage_Buffer(
                data: start,
                height: vImagePixelCount(crop.height),
                width: vImagePixelCount(crop.width),
                rowBytes: stride
            )
            var output = vImage_Buffer(
                data: destination,
                height: vImagePixelCount(dimensions.height),
                width: vImagePixelCount(dimensions.width),
                rowBytes: rowBytes
            )
            guard
                vImageScale_ARGB8888(
                    &input,
                    &output,
                    nil,
                    vImage_Flags(kvImageHighQualityResampling)
                ) == kvImageNoError
            else {
                throw mediaError("Failed to scale BGRA video pixels")
            }
        }

        if rotation != .rotation0 {
            var rotated = Data(count: byteCount)
            try data.withUnsafeBytes { sourceBytes in
                try rotated.withUnsafeMutableBytes { destinationBytes in
                    guard let source = sourceBytes.baseAddress,
                        let destination = destinationBytes.baseAddress
                    else {
                        throw mediaError("Failed to allocate rotated BGRA video data")
                    }

                    var input = vImage_Buffer(
                        data: UnsafeMutableRawPointer(mutating: source),
                        height: vImagePixelCount(dimensions.height),
                        width: vImagePixelCount(dimensions.width),
                        rowBytes: dimensions.width * 4
                    )
                    var output = vImage_Buffer(
                        data: destination,
                        height: vImagePixelCount(outputHeight),
                        width: vImagePixelCount(outputWidth),
                        rowBytes: outputWidth * 4
                    )
                    var background: Pixel_8888 = (0, 0, 0, 0)
                    guard
                        vImageRotate90_ARGB8888(
                            &input,
                            &output,
                            rotationConstant(for: rotation),
                            &background,
                            vImage_Flags(kvImageNoFlags)
                        ) == kvImageNoError
                    else {
                        throw mediaError("Failed to rotate BGRA video pixels")
                    }
                }
            }

            data = rotated
        }

        return try VideoFrame(
            format: VideoFormat(
                width: outputWidth,
                height: outputHeight,
                pixelFormat: .bgra
            ),
            timestampUs: timestampUs,
            planes: [
                VideoFramePlane(
                    data: data,
                    stride: outputWidth * 4
                )
            ]
        )
    }

    /// Crops and scales the NV12 luma and chroma planes.
    ///
    /// - Parameters:
    ///   - lumaBaseAddress: The source luma address.
    ///   - lumaStride: The source luma row stride.
    ///   - chromaBaseAddress: The source chroma address.
    ///   - chromaStride: The source chroma row stride.
    ///   - crop: The even-aligned crop rectangle in source coordinates.
    ///   - outputWidth: The scaled width, in pixels.
    ///   - outputHeight: The scaled height, in pixels.
    ///
    /// - Returns: Contiguous NV12 luma and chroma data.
    ///
    /// - Throws: An error if allocation or plane scaling fails.
    private static func scale(
        lumaBaseAddress: UnsafeMutableRawPointer,
        lumaStride: Int,
        chromaBaseAddress: UnsafeMutableRawPointer,
        chromaStride: Int,
        crop: (x: Int, y: Int, width: Int, height: Int),
        outputWidth: Int,
        outputHeight: Int
    ) throws -> Data {
        let lumaLength = outputWidth * outputHeight
        var data = Data(count: lumaLength + lumaLength / 2)
        try data.withUnsafeMutableBytes { bytes in
            guard let destination = bytes.baseAddress else {
                throw mediaError("Failed to allocate decoded NV12 video data")
            }

            if crop.width == outputWidth, crop.height == outputHeight {
                let luma = lumaBaseAddress.advanced(by: crop.y * lumaStride + crop.x)
                let chroma = chromaBaseAddress.advanced(by: crop.y / 2 * chromaStride + crop.x)

                for row in 0..<outputHeight {
                    memcpy(
                        destination.advanced(by: row * outputWidth),
                        luma.advanced(by: row * lumaStride),
                        outputWidth
                    )
                }

                for row in 0..<(outputHeight / 2) {
                    memcpy(
                        destination.advanced(by: lumaLength + row * outputWidth),
                        chroma.advanced(by: row * chromaStride),
                        outputWidth
                    )
                }

                return
            }

            var sourceLuma = vImage_Buffer(
                data: lumaBaseAddress.advanced(
                    by: crop.y * lumaStride + crop.x
                ),
                height: vImagePixelCount(crop.height),
                width: vImagePixelCount(crop.width),
                rowBytes: lumaStride
            )
            var targetLuma = vImage_Buffer(
                data: destination,
                height: vImagePixelCount(outputHeight),
                width: vImagePixelCount(outputWidth),
                rowBytes: outputWidth
            )
            let flags = vImage_Flags(kvImageHighQualityResampling)
            guard
                vImageScale_Planar8(
                    &sourceLuma,
                    &targetLuma,
                    nil,
                    flags
                ) == kvImageNoError
            else {
                throw mediaError("Failed to scale decoded NV12 luma data")
            }

            var sourceChroma = vImage_Buffer(
                data: chromaBaseAddress.advanced(
                    by: crop.y / 2 * chromaStride + crop.x
                ),
                height: vImagePixelCount(crop.height / 2),
                width: vImagePixelCount(crop.width / 2),
                rowBytes: chromaStride
            )
            var targetChroma = vImage_Buffer(
                data: destination.advanced(by: lumaLength),
                height: vImagePixelCount(outputHeight / 2),
                width: vImagePixelCount(outputWidth / 2),
                rowBytes: outputWidth
            )
            guard
                vImageScale_CbCr8(
                    &sourceChroma,
                    &targetChroma,
                    nil,
                    flags
                ) == kvImageNoError
            else {
                throw mediaError("Failed to scale decoded NV12 chroma data")
            }
        }

        return data
    }

    /// Rotates contiguous NV12 pixels.
    ///
    /// - Parameters:
    ///   - data: The source NV12 data.
    ///   - sourceWidth: The source width, in pixels.
    ///   - sourceHeight: The source height, in pixels.
    ///   - rotation: The rotation to apply.
    ///
    /// - Returns: The rotated NV12 data, or the source data for zero rotation.
    ///
    /// - Throws: An error if allocation or plane rotation fails.
    private static func rotate(
        _ data: Data,
        sourceWidth: Int,
        sourceHeight: Int,
        rotation: VideoRotation
    ) throws -> Data {
        guard rotation != .rotation0 else {
            return data
        }

        let swapsDimensions =
            rotation == .rotation90
            || rotation == .rotation270
        let outputWidth = swapsDimensions ? sourceHeight : sourceWidth
        let outputHeight = swapsDimensions ? sourceWidth : sourceHeight
        let sourceLumaLength = sourceWidth * sourceHeight
        let outputLumaLength = outputWidth * outputHeight
        var output = Data(count: outputLumaLength + outputLumaLength / 2)

        try data.withUnsafeBytes { sourceBytes in
            try output.withUnsafeMutableBytes { outputBytes in
                guard let source = sourceBytes.baseAddress, let destination = outputBytes.baseAddress else {
                    throw mediaError(
                        "Failed to allocate rotated NV12 video data"
                    )
                }

                let rotationConstant = rotationConstant(for: rotation)
                var sourceLuma = vImage_Buffer(
                    data: UnsafeMutableRawPointer(mutating: source),
                    height: vImagePixelCount(sourceHeight),
                    width: vImagePixelCount(sourceWidth),
                    rowBytes: sourceWidth
                )
                var targetLuma = vImage_Buffer(
                    data: destination,
                    height: vImagePixelCount(outputHeight),
                    width: vImagePixelCount(outputWidth),
                    rowBytes: outputWidth
                )
                guard
                    vImageRotate90_Planar8(
                        &sourceLuma,
                        &targetLuma,
                        rotationConstant,
                        0,
                        vImage_Flags(kvImageNoFlags)
                    ) == kvImageNoError
                else {
                    throw mediaError("Failed to rotate decoded NV12 luma data")
                }

                var sourceChroma = vImage_Buffer(
                    data: UnsafeMutableRawPointer(mutating: source).advanced(
                        by: sourceLumaLength
                    ),
                    height: vImagePixelCount(sourceHeight / 2),
                    width: vImagePixelCount(sourceWidth / 2),
                    rowBytes: sourceWidth
                )
                var targetChroma = vImage_Buffer(
                    data: destination.advanced(by: outputLumaLength),
                    height: vImagePixelCount(outputHeight / 2),
                    width: vImagePixelCount(outputWidth / 2),
                    rowBytes: outputWidth
                )
                guard
                    vImageRotate90_Planar16U(
                        &sourceChroma,
                        &targetChroma,
                        rotationConstant,
                        0,
                        vImage_Flags(kvImageNoFlags)
                    ) == kvImageNoError
                else {
                    throw mediaError(
                        "Failed to rotate decoded NV12 chroma data"
                    )
                }
            }
        }

        return output
    }

    /// Resolves scaled dimensions before rotation.
    ///
    /// - Parameters:
    ///   - outputWidth: The final display width.
    ///   - outputHeight: The final display height.
    ///   - rotation: The rotation applied after scaling.
    ///
    /// - Returns: The width and height before rotation.
    private static func scaledDimensions(
        outputWidth: Int,
        outputHeight: Int,
        rotation: VideoRotation
    ) -> (width: Int, height: Int) {
        switch rotation {
        case .rotation90, .rotation270:
            (outputHeight, outputWidth)
        case .rotation0, .rotation180:
            (outputWidth, outputHeight)
        }
    }

    /// Converts a display rotation to a vImage quarter-turn constant.
    ///
    /// - Parameter rotation: The video display rotation.
    ///
    /// - Returns: The vImage rotation constant.
    private static func rotationConstant(
        for rotation: VideoRotation
    ) -> UInt8 {
        switch rotation {
        case .rotation0:
            0
        case .rotation90:
            3
        case .rotation180:
            2
        case .rotation270:
            1
        }
    }

    /// Resolves a centered crop matching the target aspect ratio.
    ///
    /// - Parameters:
    ///   - sourceWidth: The source width.
    ///   - sourceHeight: The source height.
    ///   - targetWidth: The target width.
    ///   - targetHeight: The target height.
    ///
    /// - Returns: A crop rectangle with even-aligned origin and dimensions for NV12.
    private static func centerCrop(
        sourceWidth: Int,
        sourceHeight: Int,
        targetWidth: Int,
        targetHeight: Int
    ) -> (x: Int, y: Int, width: Int, height: Int) {
        let sourceAspectRatio = Double(sourceWidth) / Double(sourceHeight)
        let targetAspectRatio = Double(targetWidth) / Double(targetHeight)
        var cropWidth = sourceWidth
        var cropHeight = sourceHeight

        if sourceAspectRatio > targetAspectRatio {
            cropWidth = evenFloor(
                Double(sourceHeight) * targetAspectRatio
            )
        } else if sourceAspectRatio < targetAspectRatio {
            cropHeight = evenFloor(
                Double(sourceWidth) / targetAspectRatio
            )
        }

        return (
            x: evenOffset(Double(sourceWidth - cropWidth) / 2),
            y: evenOffset(Double(sourceHeight - cropHeight) / 2),
            width: cropWidth,
            height: cropHeight
        )
    }

    /// Rounds down to an even dimension of at least two pixels.
    ///
    /// - Parameter value: The dimension to align.
    ///
    /// - Returns: An even dimension of at least 2.
    private static func evenFloor(
        _ value: Double
    ) -> Int {
        max(
            Int(floor(value)) / 2 * 2,
            2
        )
    }

    /// Rounds down to a nonnegative, even offset.
    ///
    /// - Parameter value: The offset to align.
    ///
    /// - Returns: A nonnegative, even offset.
    private static func evenOffset(
        _ value: Double
    ) -> Int {
        max(
            Int(floor(value)) / 2 * 2,
            0
        )
    }

    /// Creates a video conversion error.
    ///
    /// - Parameter message: The error description.
    ///
    /// - Returns: A media error with the specified description.
    private static func mediaError(
        _ message: String
    ) -> XmaxError {
        XmaxError(
            code: .mediaError,
            message: message
        )
    }
}

extension VideoFrameConverter {

    /// Creates an IOSurface pool for preview or local frame callbacks.
    static func makePixelBufferPool(for format: VideoFormat) throws -> CVPixelBufferPool {
        let pixelFormat: OSType
        switch format.pixelFormat {
        case .nv12: pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        case .bgra: pixelFormat = kCVPixelFormatType_32BGRA
        default: throw invalidImageFrameError
        }

        let attributes: [String: Any] = [
            kCVPixelBufferWidthKey as String: format.width,
            kCVPixelBufferHeightKey as String: format.height,
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as CFDictionary
        ]
        var pool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess,
            let pool
        else {
            throw invalidImageFrameError
        }
        return pool
    }

    /// Copies a local frame's pixels into a buffer that the caller can retain.
    static func makePixelBuffer(_ frame: VideoFrame, pool: CVPixelBufferPool? = nil) throws -> CVPixelBuffer {
        switch frame.format.pixelFormat {
        case .bgra: try makeBGRAPixelBuffer(frame, pool: pool)
        case .nv12: try makeNV12PixelBuffer(frame, pool: pool)
        default: throw invalidImageFrameError
        }
    }

    /// Copies BGRA pixels into a displayable buffer.
    ///
    /// - Parameters:
    ///   - frame: The single-plane BGRA frame.
    ///   - pool: A matching buffer pool, or `nil` for standalone allocation.
    ///
    /// - Returns: An IOSurface buffer owning the frame's pixels.
    ///
    /// - Throws: An error if frame layout is invalid or allocation or copying fails.
    private static func makeBGRAPixelBuffer(
        _ frame: VideoFrame,
        pool: CVPixelBufferPool? = nil
    ) throws -> CVPixelBuffer {
        let width = frame.format.width
        let height = frame.format.height
        let (rowBytes, overflow) = width.multipliedReportingOverflow(by: 4)
        guard frame.format.pixelFormat == .bgra, width > 0, height > 0,
            !overflow, frame.planes.count == 1
        else {
            throw invalidImageFrameError
        }

        var buffer: CVPixelBuffer?
        let status: CVReturn
        if let pool {
            status = CVPixelBufferPoolCreatePixelBuffer(
                nil,
                pool,
                &buffer
            )
        } else {
            status = CVPixelBufferCreate(
                nil,
                width,
                height,
                kCVPixelFormatType_32BGRA,
                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
                &buffer
            )
        }

        guard status == kCVReturnSuccess, let buffer,
            CVPixelBufferGetWidth(buffer) == width,
            CVPixelBufferGetHeight(buffer) == height,
            CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
            CVPixelBufferLockBaseAddress(
                buffer,
                []
            ) == kCVReturnSuccess
        else {
            throw invalidImageFrameError
        }
        defer {
            CVPixelBufferUnlockBaseAddress(
                buffer,
                []
            )
        }

        try copyPlane(
            frame.planes[0],
            rowByteCount: rowBytes,
            rowCount: height,
            destination: CVPixelBufferGetBaseAddress(buffer),
            destinationStride: CVPixelBufferGetBytesPerRow(buffer)
        )
        return buffer
    }

    /// Copies a validated NV12 frame into an IOSurface buffer.
    ///
    /// - Parameters:
    ///   - frame: The NV12 frame to copy.
    ///   - pool: The reusable buffer pool, or `nil` for standalone allocation.
    ///
    /// - Returns: The pixel buffer containing luma and chroma planes.
    ///
    /// - Throws: An error if layout is invalid or allocation, locking, or copying fails.
    private static func makeNV12PixelBuffer(
        _ frame: VideoFrame,
        pool: CVPixelBufferPool? = nil
    ) throws -> CVPixelBuffer {
        let width = frame.format.width
        let height = frame.format.height
        guard frame.format.pixelFormat == .nv12,
            width > 0,
            height > 0,
            width.isMultiple(of: 2),
            height.isMultiple(of: 2),
            frame.planes.count == 2
        else {
            throw invalidImageFrameError
        }

        var pixelBuffer: CVPixelBuffer?
        let attributes =
            [
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
            ] as CFDictionary
        let status: CVReturn
        if let pool {
            status = CVPixelBufferPoolCreatePixelBuffer(
                kCFAllocatorDefault,
                pool,
                &pixelBuffer
            )
        } else {
            status = CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                attributes,
                &pixelBuffer
            )
        }

        guard status == kCVReturnSuccess, let pixelBuffer,
            CVPixelBufferGetWidth(pixelBuffer) == width,
            CVPixelBufferGetHeight(pixelBuffer) == height,
            CVPixelBufferGetPixelFormatType(pixelBuffer)
                == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        else {
            throw invalidImageFrameError
        }

        guard
            CVPixelBufferLockBaseAddress(
                pixelBuffer,
                []
            ) == kCVReturnSuccess
        else {
            throw invalidImageFrameError
        }
        defer {
            CVPixelBufferUnlockBaseAddress(
                pixelBuffer,
                []
            )
        }

        try copyPlane(
            frame.planes[0],
            rowByteCount: width,
            rowCount: height,
            destination: CVPixelBufferGetBaseAddressOfPlane(
                pixelBuffer,
                0
            ),
            destinationStride: CVPixelBufferGetBytesPerRowOfPlane(
                pixelBuffer,
                0
            )
        )

        try copyPlane(
            frame.planes[1],
            rowByteCount: width,
            rowCount: height / 2,
            destination: CVPixelBufferGetBaseAddressOfPlane(
                pixelBuffer,
                1
            ),
            destinationStride: CVPixelBufferGetBytesPerRowOfPlane(
                pixelBuffer,
                1
            )
        )

        return pixelBuffer
    }

    /// Copies the valid rows of a pixel plane.
    ///
    /// - Parameters:
    ///   - plane: The source pixels and row stride.
    ///   - rowByteCount: The bytes to copy per row.
    ///   - rowCount: The row count.
    ///   - destination: The destination plane address.
    ///   - destinationStride: The destination row stride.
    ///
    /// - Throws: An error if source or destination cannot contain the requested region.
    private static func copyPlane(
        _ plane: VideoFramePlane,
        rowByteCount: Int,
        rowCount: Int,
        destination: UnsafeMutableRawPointer?,
        destinationStride: Int
    ) throws {
        let (sourceLength, sourceLengthOverflow) = plane.stride
            .multipliedReportingOverflow(by: rowCount)
        guard let destination,
            rowByteCount > 0,
            rowCount > 0,
            plane.stride >= rowByteCount,
            destinationStride >= rowByteCount,
            !sourceLengthOverflow,
            plane.byteLength >= sourceLength,
            plane.byteOffset <= plane.data.count - sourceLength
        else {
            throw invalidImageFrameError
        }

        plane.data.withUnsafeBytes { bytes in
            guard let source = bytes.baseAddress else {
                return
            }

            let sourceStart = source.advanced(by: plane.byteOffset)
            if plane.stride == rowByteCount, destinationStride == rowByteCount {
                memcpy(
                    destination,
                    sourceStart,
                    sourceLength
                )
                return
            }

            for row in 0..<rowCount {
                memcpy(
                    destination.advanced(by: row * destinationStride),
                    sourceStart.advanced(by: row * plane.stride),
                    rowByteCount
                )
            }
        }
    }

    private static var invalidImageFrameError: XmaxError {
        XmaxError(code: .mediaError, message: "Image preview frame is invalid")
    }
}
