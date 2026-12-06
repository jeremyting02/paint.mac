import CoreGraphics
import Foundation
import Testing
@testable import Paint

struct StraightAlphaPixelTests {
    @Test func decodedPNGPreservesHiddenAndLowAlphaRGB() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("reference-pixels/input.png")
        let image = try PaintFiles.readRaster(Data(contentsOf: url), expected: .png)
        let decoded = try #require(BGRA8.pixels(from: image))
        let samples = [
            (992, UInt8(0)), (993, 1), (994, 2), (1000, 96), (1015, 64), (1022, 254)
        ]
        for (index, alpha) in samples {
            #expect(decoded.subdata(in: index * 4..<(index + 1) * 4) == Data([67, 116, 201, alpha]))
        }
    }

    @Test func bgraImageRoundTripsFullyTransparentAndLowAlphaPixels() throws {
        let pixels = Data([67, 116, 201, 0, 11, 34, 179, 1, 56, 201, 79, 2, 200, 110, 20, 255])
        let image = try #require(BGRA8.image(from: pixels, width: 2, height: 2))
        #expect(BGRA8.pixels(from: image) == pixels)
    }

    @Test func croppedProviderKeepsOriginalRowSpacingAndPixelValues() throws {
        let source = Data(0..<48)
        let image = try #require(BGRA8.image(from: source, width: 4, height: 3))
        let crop = try #require(image.cropping(to: CGRect(x: 1, y: 1, width: 2, height: 2)))
        #expect(BGRA8.pixels(from: crop) == Data(20..<28) + Data(36..<44))
    }

    @Test func pngBitDepthControlsPreserveAlphaOrCompositeOverWhite() throws {
        let pixels = Data([67, 116, 201, 0, 11, 34, 179, 64, 56, 201, 79, 128, 200, 110, 20, 255])
        let image = try #require(BGRA8.image(from: pixels, width: 2, height: 2))
        for mode in [PaintFiles.PNGDepth.autoDetect, .rgba32] {
            let data = try PaintFiles.rasterData(image, as: .png, pngDepth: mode)
            #expect(Array(data[24..<26]) == [8, 6])
            let decoded = try PaintFiles.readRaster(data, expected: .png)
            #expect(BGRA8.pixels(from: decoded) == pixels)
        }
        let data = try PaintFiles.rasterData(image, as: .png, pngDepth: .rgb24)
        #expect(Array(data[24..<26]) == [8, 2])
        let decoded = try PaintFiles.readRaster(data, expected: .png)
        let opaque = try #require(BGRA8.pixels(from: decoded))
        #expect(opaque.prefix(4) == Data(repeating: 255, count: 4))
        #expect(opaque.suffix(4) == pixels.suffix(4))
    }

    @Test(arguments: [false, true])
    func pngAutoDetectPreservesPixelsAndColorSpaceOnOddWidth(wideGamut: Bool) throws {
        let width = 257, height = 128
        var pixels = Data()
        var random: UInt32 = 79
        for _ in 0..<(width * height) {
            random = 1_664_525 &* random &+ 1_013_904_223
            let color = UInt8(random >> 28)
            pixels.append(contentsOf: [color &* 17, color &* 101, color &* 37, 255])
        }
        let space = wideGamut ? try #require(CGColorSpace(name: CGColorSpace.displayP3)) : BGRA8.sRGB
        let image = try #require(BGRA8.image(from: pixels, width: width, height: height, colorSpace: space))
        let dpi = try #require(ImageResolution(horizontal: 144, vertical: 96))
        let data = try PaintFiles.rasterData(image, as: .png, resolution: dpi, pngDepth: .autoDetect)
        #expect(Array(data[24..<26]) == (wideGamut ? [8, 2] : [4, 3]))
        let decoded = try PaintFiles.decodeRaster(data, expected: .png)
        #expect(BGRA8.pixels(from: decoded.image, in: space) == pixels)
        if wideGamut { #expect(decoded.colorProfile?.name.contains("Display P3") == true) }
        let decodedDPI = try #require(decoded.resolution)
        #expect(abs(decodedDPI.horizontal - dpi.horizontal) < 0.1)
        #expect(abs(decodedDPI.vertical - dpi.vertical) < 0.1)
    }
}
