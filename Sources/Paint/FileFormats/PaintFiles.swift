import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum RasterFormat: String, CaseIterable {
    case png = "public.png"
    case jpeg = "public.jpeg"
    case tiff = "public.tiff"
    case bmp = "com.microsoft.bmp"
    case gif = "com.compuserve.gif"
    case heic = "public.heic"
    case heif = "public.heif"
    case webp = "org.webmproject.webp"
    case avif = "public.avif"
    case jpegXL = "public.jpeg-xl"
    case dds = "com.microsoft.dds"
    case tga = "com.truevision.tga-image"

    static let readable = supported(by: CGImageSourceCopyTypeIdentifiers())
    static let writable: [Self] = {
        let installed = supported(by: CGImageDestinationCopyTypeIdentifiers())
        let needsProbe: Set<Self> = [.heic, .avif, .dds]
        let bitmap = LayerStack.makeBitmap(width: 64, height: 64)
        bitmap?.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        bitmap?.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let sample = bitmap?.makeImage()
        return installed.filter { format in
            // Codec identifiers can be advertised even when the corresponding hardware encoder is unavailable.
            guard needsProbe.contains(format) else { return true }
            return sample.flatMap { try? PaintFiles.rasterData($0, as: format) } != nil
        }
    }()

    private static func supported(by identifiers: CFArray) -> [Self] {
        let supported = Set(identifiers as? [String] ?? [])
        return allCases.filter { supported.contains($0.rawValue) }
    }

    var contentType: UTType { UTType(rawValue) ?? UTType(importedAs: rawValue, conformingTo: .image) }

    var filenameExtension: String {
        switch self {
        case .avif: return "avif"
        case .dds: return "dds"
        case .tga: return "tga"
        default: return contentType.preferredFilenameExtension ?? rawValue
        }
    }

    var displayName: String {
        switch self {
        case .jpeg: return "JPEG"
        case .jpegXL: return "JPEG XL"
        case .webp: return "WebP"
        default: return filenameExtension.uppercased()
        }
    }

    var isLossy: Bool { self == .jpeg || self == .heic || self == .avif || self == .webp || self == .jpegXL }

    var preservesColorProfile: Bool {
        switch self {
        case .png, .jpeg, .tiff, .heic, .heif, .webp, .avif, .jpegXL: return true
        case .bmp, .gif, .dds, .tga: return false
        }
    }
}

enum PaintFiles {
    enum PNGDepth: String, CaseIterable {
        case autoDetect = "Auto-detect"
        case rgba32 = "32-bit"
        case rgb24 = "24-bit"
    }

    struct Raster {
        let image: CGImage
        let resolution: ImageResolution?
        let colorProfile: RGBColorProfile?
        let metadata: [PDNMetadata]
    }

    static func readClipboardImage(_ data: Data) -> CGImage? { try? readRaster(data) }

    static func layersForImport(from url: URL) throws -> [PaintLayer] {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let name = url.deletingPathExtension().lastPathComponent
        let layers = if url.pathExtension.lowercased() == "pdn" {
            try PDNFile.read(data).layers
        } else {
            [PaintLayer(name: "Background", image: try readRaster(data))]
        }
        return layers.map { layer in
            var imported = layer
            imported.name = "\(name): \(layer.name)"
            imported.isBackground = false
            return imported
        }
    }

    static func readRaster(_ data: Data, expected: RasterFormat? = nil) throws -> CGImage {
        try decodeRaster(data, expected: expected).image
    }

    static func decodeRaster(_ data: Data, expected: RasterFormat? = nil) throws -> Raster {
        let corrupt = CocoaError(.fileReadCorruptFile, userInfo: [
            NSLocalizedDescriptionKey: "The file could not be read as a supported bitmap image."
        ])
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              let format = RasterFormat(rawValue: type), expected == nil || expected == format,
              (format != .png || CGImageSourceGetCount(source) == 1) else { throw corrupt }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw corrupt }

        guard LayerStack.supportsCanvas(width: width, height: height) else {
            throw CocoaError(.fileReadTooLarge, userInfo: [
                NSLocalizedDescriptionKey: "Images can be at most \(LayerStack.maximumDimension.formatted()) pixels per side."
            ])
        }

        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let image: CGImage?
        if (2...8).contains(orientation) {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                           kCGImageSourceCreateThumbnailWithTransform: true,
                                           kCGImageSourceThumbnailMaxPixelSize: max(width, height)]
            image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(source, index, nil)
        }
        guard let image, CGImageSourceGetStatusAtIndex(source, index) == .statusComplete else { throw corrupt }
        let resolution: ImageResolution? = if let horizontal = properties[kCGImagePropertyDPIWidth] as? Double,
                                             let vertical = properties[kCGImagePropertyDPIHeight] as? Double {
            ImageResolution(horizontal: horizontal, vertical: vertical)
        } else {
            nil
        }
        let profile = RGBColorProfile.usefulProfile(for: image.colorSpace)
        let raster: CGImage
        if profile == nil, image.colorSpace?.name != CGColorSpace.sRGB {
            // PDN stores RGB pixels. Normalize the appearance of sources without a usable RGB profile.
            guard let pixels = BGRA8.pixels(from: image),
                  let converted = BGRA8.image(from: pixels, width: image.width, height: image.height)
            else { throw corrupt }
            raster = converted
        } else {
            raster = image
        }
        return Raster(image: raster, resolution: (5...8).contains(orientation) ? resolution?.transposed : resolution,
                      colorProfile: profile, metadata: format == .png ? PNGTextMetadata.read(from: data) : [])
    }

    static func pngData(_ image: CGImage) throws -> Data { try rasterData(image, as: .png) }

    static func rasterData(_ stack: LayerStack, as format: RasterFormat, quality: Double = 0.9) throws -> Data {
        guard let image = stack.flattenedLayer()?.image else { throw CocoaError(.fileWriteUnknown) }
        return try rasterData(image, as: format, quality: quality, resolution: stack.resolution, metadata: stack.metadata)
    }

    static func rasterData(_ image: CGImage, as format: RasterFormat, quality: Double = 0.9,
                           resolution: ImageResolution? = nil, pngDepth: PNGDepth? = nil,
                           metadata: [PDNMetadata] = []) throws -> Data {
        if format == .png {
            let data = if let pngDepth { try pngData(image, depth: pngDepth, resolution: resolution) }
                       else { try encodeRaster(image, as: format, quality: quality, resolution: resolution) }
            return PNGTextMetadata.appending(metadata, to: data)
        }
        return try encodeRaster(image, as: format, quality: quality, resolution: resolution)
    }

    private static func encodeRaster(_ image: CGImage, as format: RasterFormat, quality: Double,
                                     resolution: ImageResolution?) throws -> Data {
        let bytes = NSMutableData()
        let failure = CocoaError(.fileWriteUnknown, userInfo: [
            NSLocalizedDescriptionKey: "The installed encoder could not export this image as \(format.displayName)."
        ])
        guard let destination = CGImageDestinationCreateWithData(bytes, format.rawValue as CFString, 1, nil)
        else { throw failure }
        // Image I/O's AVIF encoder rejects 1.0, which requests its unavailable lossless mode.
        let maximumQuality = format == .avif ? 0.99 : 1.0
        var properties: [CFString: Any] = format.isLossy
            ? [kCGImageDestinationLossyCompressionQuality: min(maximumQuality, max(0, quality))] : [:]
        if let resolution {
            properties[kCGImagePropertyDPIWidth] = resolution.horizontal
            properties[kCGImagePropertyDPIHeight] = resolution.vertical
        }
        let output: CGImage
        if format == .jpeg || format == .bmp {
            // These output formats use an opaque matte for transparent pixels.
            let outputSpace = format.preservesColorProfile && image.colorSpace?.model == .rgb
                ? image.colorSpace ?? BGRA8.sRGB : BGRA8.sRGB
            guard let bitmap = LayerStack.makeBitmap(width: image.width, height: image.height, colorSpace: outputSpace) else {
                throw CocoaError(.fileWriteUnknown)
            }
            let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            bitmap.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            bitmap.fill(bounds)
            bitmap.draw(image, in: bounds)
            guard let flattened = bitmap.makeImage() else { throw CocoaError(.fileWriteUnknown) }
            output = flattened
        } else if !format.preservesColorProfile, image.colorSpace?.model == .rgb,
                  image.colorSpace?.name != CGColorSpace.sRGB {
            guard let pixels = BGRA8.pixels(from: image),
                  let converted = BGRA8.image(from: pixels, width: image.width, height: image.height)
            else { throw failure }
            output = converted
        } else {
            output = image
        }
        CGImageDestinationAddImage(destination, output, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw failure }
        return bytes as Data
    }

    private static func pngData(_ image: CGImage, depth: PNGDepth, resolution: ImageResolution?) throws -> Data {
        let colorSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? BGRA8.sRGB
        func encode(_ image: CGImage) throws -> Data {
            try encodeRaster(image, as: .png, quality: 0.9, resolution: resolution)
        }
        func encodeOpaque() throws -> Data {
            guard let bitmap = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: colorSpace,
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { throw CocoaError(.fileWriteUnknown) }
            let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            bitmap.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            bitmap.fill(bounds)
            bitmap.draw(image, in: bounds)
            guard let opaque = bitmap.makeImage() else { throw CocoaError(.fileWriteUnknown) }
            return try encode(opaque)
        }

        if depth == .rgb24 { return try encodeOpaque() }
        guard let pixels = BGRA8.pixels(from: image, in: colorSpace),
              let straight = BGRA8.image(from: pixels, width: image.width, height: image.height, colorSpace: colorSpace)
        else { throw CocoaError(.fileWriteUnknown) }
        if depth == .rgba32 { return try encode(straight) }
        let isOpaque = pixels.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            stride(from: 3, to: bytes.count, by: 4).allSatisfy { bytes[$0] == 255 }
        }
        guard isOpaque else { return try encode(straight) }
        let opaque = try encodeOpaque()
        // Image I/O can omit the base ICC profile when encoding an indexed image.
        guard colorSpace == BGRA8.sRGB,
              let indexed = indexedPNGImage(pixels, width: image.width, height: image.height, colorSpace: colorSpace),
              let smaller = try? encode(indexed), smaller.count < opaque.count else { return opaque }
        return smaller
    }

    private static func indexedPNGImage(_ pixels: Data, width: Int, height: Int,
                                        colorSpace: CGColorSpace) -> CGImage? {
        var palette = [UInt8]()
        var entries = [UInt32: UInt8]()
        var indices = Data()
        indices.reserveCapacity(width * height)
        let fits = pixels.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for offset in stride(from: 0, to: bytes.count, by: 4) {
                let key = bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
                if let index = entries[key] {
                    indices.append(index)
                } else {
                    guard entries.count < 256 else { return false }
                    let index = UInt8(entries.count)
                    entries[key] = index
                    palette.append(contentsOf: [bytes[offset + 2], bytes[offset + 1], bytes[offset]])
                    indices.append(index)
                }
            }
            return true
        }
        guard fits, let indexed = CGColorSpace(indexedBaseSpace: colorSpace, last: entries.count - 1,
                                               colorTable: palette) else { return nil }
        let bits = entries.count <= 16 ? 4 : 8
        let rowBytes = (width * bits + 7) / 8
        let packed: Data
        if bits == 4 {
            var rows = Data(count: rowBytes * height)
            rows.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
                for y in 0..<height {
                    for x in 0..<width {
                        let index = indices[y * width + x]
                        let offset = y * rowBytes + x / 2
                        bytes[offset] |= x.isMultiple(of: 2) ? index << 4 : index
                    }
                }
            }
            packed = rows
        } else {
            packed = indices
        }
        guard let provider = CGDataProvider(data: packed as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: bits, bitsPerPixel: bits,
                       bytesPerRow: rowBytes, space: indexed, bitmapInfo: [], provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
