import AppKit
import Testing
@testable import Paint

struct BoltBaitEffectTests {
    private func layer(_ bytes: [UInt8], width: Int) throws -> PaintLayer {
        let pixels = Data(bytes)
        let image = try #require(BGRA8.image(from: pixels, width: width, height: bytes.count / (width * 4)))
        return PaintLayer(name: "Fixture", image: image, pdnPixels: pixels)
    }

    @Test func alphaCommandsKeepStraightColorAndSupportInvertedMasks() throws {
        let source = try layer([10, 20, 30, 128, 90, 100, 110, 0], width: 2)
        let input = try #require(RasterFilter.Input(layer: source, selection: nil))
        #expect(input.render(RasterFilter.transparencyAdjustment, values: [-50, 0])?.pdnPixels
                == Data([10, 20, 30, 64, 90, 100, 110, 0]))
        #expect(input.render(RasterFilter.transparencyAdjustment, values: [100, 1])?.pdnPixels
                == Data([10, 20, 30, 255, 255, 255, 255, 255]))
        let alphaToGray = try #require(RasterFilter.effects.first { $0.title == "Switch Alpha to Gray" })
        #expect(input.render(alphaToGray, values: [0])?.pdnPixels == Data([128, 128, 128, 255, 0, 0, 0, 255]))
        #expect(input.render(alphaToGray, values: [1])?.pdnPixels == Data([127, 127, 127, 255, 255, 255, 255, 255]))

        let grayscale = try layer([0, 0, 0, 255, 128, 128, 128, 128, 255, 255, 255, 255], width: 3)
        let grayInput = try #require(RasterFilter.Input(layer: grayscale, selection: nil))
        let grayToAlpha = try #require(RasterFilter.effects.first { $0.title == "Switch Gray to Alpha" })
        #expect(grayInput.render(grayToAlpha, values: [0])?.pdnPixels == Data([0, 0, 0, 255, 0, 0, 0, 64, 0, 0, 0, 0]))
        #expect(grayInput.render(grayToAlpha, values: [1])?.pdnPixels
                == Data([255, 255, 255, 0, 255, 255, 255, 64, 255, 255, 255, 255]))
    }

    @Test func flipsOperateWithinAnOffsetSelection() throws {
        let colors: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]
        let source = try layer(colors.flatMap { [$0, 0, 0, 255] }, width: 4)
        let selection = try #require(SelectionOutline(rect: CGRect(x: 1, y: 0, width: 2, height: 2)))
        let input = try #require(RasterFilter.Input(layer: source, selection: selection))
        let horizontal = try #require(RasterFilter.effects.first { $0.title == "Flip Horizontal" })
        let vertical = try #require(RasterFilter.effects.first { $0.title == "Flip Vertical" })
        let h = try #require(input.render(horizontal, values: [])?.pdnPixels)
        let v = try #require(input.render(vertical, values: [])?.pdnPixels)
        #expect(stride(from: 0, to: h.count, by: 4).map { h[$0] } == [1, 2, 3, 4, 5, 7, 6, 8, 9, 11, 10, 12])
        #expect(stride(from: 0, to: v.count, by: 4).map { v[$0] } == [1, 2, 3, 4, 5, 10, 11, 8, 9, 6, 7, 12])
    }

    @Test func imageSourcesTileAndUseEitherMaskChannel() throws {
        let texture = try layer([0, 0, 0, 128, 255, 255, 255, 64], width: 2)
        let source = try layer([10, 20, 30, 128, 40, 50, 60, 128, 70, 80, 90, 128], width: 3)
        let inputs: [ImageSourceEffect.Source] = [.init(image: texture.image, name: "Fixture")]
        let draw = try #require(RasterFilter.Input(layer: source, selection: nil))
        for effect in [ImageSourceEffect.fillFile, .fillClipboard] {
            let filter = try #require(effect.filter(sources: inputs))
            #expect(draw.render(filter, values: [100, 0, 0])?.pdnPixels
                    == Data([0, 0, 0, 128, 255, 255, 255, 64, 0, 0, 0, 128]))
        }
        let read = try #require(ImageSourceEffect.applyAlphaMask.filter(sources: inputs))
        let paste = try #require(ImageSourceEffect.pasteAlpha.filter(sources: inputs))
        #expect(draw.render(read, values: [0, 0, 0, 0])?.pdnPixels
                == Data([10, 20, 30, 0, 40, 50, 60, 255, 70, 80, 90, 128]))
        #expect(draw.render(paste, values: [1, 1, 0, 100, 0, 0])?.pdnPixels
                == Data([10, 20, 30, 64, 40, 50, 60, 32, 70, 80, 90, 128]))
    }

    @Test func gridAndDitheringProduceDeterministicPatterns() throws {
        let source = try layer(Array(repeating: [100, 100, 100, 255], count: 16).flatMap { $0 }, width: 4)
        let input = try #require(RasterFilter.Input(layer: source, selection: nil))
        let grid = try #require(RasterFilter.effects.first { $0.title == "Grid / Checkerboard" })
        let pattern = try #require(input.render(grid, values: [1, 2, 1, Double(0xff000000), Double(0xffffffff)])?.pdnPixels)
        #expect(stride(from: 0, to: 16, by: 4).map { pattern[$0] } == [0, 0, 255, 255])
        let dither = try #require(RasterFilter.effects.first { $0.title == "Floyd–Steinberg Dithering" })
        let output = try #require(input.render(dither, values: [2])?.pdnPixels)
        #expect(stride(from: 0, to: 16, by: 4).map { output[$0] } == [0, 255, 0, 0])
        #expect(input.render(dither, values: [2])?.pdnPixels == output)
    }

    @Test func repeatAlphaMaskUsesOnlyTheChosenLayerAndKeepsTheSettings() throws {
        let first = try layer([0, 0, 0, 255], width: 1)
        let chosen = try layer([255, 255, 255, 55], width: 1)
        let sources: [ImageSourceEffect.Source] = [
            .init(image: first.image, name: "First"), .init(image: chosen.image, name: "Chosen")
        ]
        let input = try #require(RasterFilter.Input(layer: first, selection: nil))
        let original = try #require(ImageSourceEffect.applyAlphaMask.filter(sources: sources))
        let values: [Double] = [1, 1, 1, 1]
        let repeated = ImageSourceEffect.repeatMask(sources[1], values: values)
        #expect(repeated.filter.controls.first?.choices == ["Chosen"])
        let output = try #require(input.render(repeated.filter, values: repeated.values)?.pdnPixels)
        #expect(output == Data([0, 0, 0, 200]))
        #expect(output == input.render(original, values: values)?.pdnPixels)
    }

    @Test func objectAndSelectionEffectsRenderFromTheirOwnMasks() throws {
        let size = 17
        let source = try layer((0..<(size * size)).flatMap { index -> [UInt8] in
            let x = index % size, y = index / size
            if (4..<13).contains(x), (4..<13).contains(y) { return [60, 120, 220, 255] }
            return [12, 34, 56, 0]
        }, width: size)
        let object = try #require(RasterFilter.Input(layer: source, selection: nil))
        let bounds = CGRect(x: 4, y: 4, width: 9, height: 9)
        let outline = try #require(SelectionOutline(rect: bounds))
        let selection = try #require(RasterFilter.Input(layer: source, selection: outline))
        for filter in RasterFilter.boltBaitEdgeEffects {
            let input = filter.category == "Object" ? object : selection
            let values = filter.controls.map(\.initial)
            let output = try #require(input.render(filter, values: values)?.pdnPixels, Comment(rawValue: filter.title))
            #expect(output != source.pdnPixels, Comment(rawValue: filter.title))
            let center = (8 * size + 8) * 4
            switch filter.title {
            case "Outline Object", "Outline Selection", "Drop Shadow Plus":
                #expect(output[center + 3] == 255)
                #expect(output[(12 * size + 13) * 4 + 3] > 0, Comment(rawValue: filter.title))
            default:
                #expect(output[(12 * size + 13) * 4 + 3] == 0, Comment(rawValue: filter.title))
            }
            #expect(input.render(filter, values: values, isCancelled: { true }) == nil)
        }
    }
    @Test(arguments: TextSourceEffect.allCases)
    func textSourceEffectsDrawAndClip(effect: TextSourceEffect) throws {
        let blank = try layer(Array(repeating: 0, count: 96 * 64 * 4), width: 96)
        let fields: [String]
        switch effect {
        case .meme: fields = ["TOP", "BOTTOM", "Helvetica-Bold"]
        case .text: fields = ["First line\nSecond line", "Helvetica-Bold"]
        case .dimensions: fields = ["25 mm"]
        case .chart: fields = ["Samples", "2, -3, 4"]
        }
        let selection = try #require(SelectionOutline(rect: CGRect(x: 10, y: 4, width: 76, height: 56)))
        let input = try #require(RasterFilter.Input(layer: blank, selection: selection))
        let filter = try #require(effect.filter(fields: fields))
        var values = filter.controls.map(\.initial)
        if effect == .text {
            values[5] = 1
            values[7] = 0
        }
        let result = try #require(input.render(filter, values: values)?.pdnPixels)
        let changed = stride(from: 3, to: result.count, by: 4).filter { result[$0] > 0 }
        #expect(!changed.isEmpty)
        if effect == .text { #expect(changed.count < 76 * 56 / 2) }
        #expect(changed.allSatisfy {
            let x = ($0 / 4) % 96, y = ($0 / 4) / 96
            return (10..<86).contains(x) && (4..<60).contains(y)
        })
    }

    @Test func seamCarvingRemovesOpaquePathsAndProtectsPartialAlpha() throws {
        let source = try layer([
            0, 0, 0, 128, 5, 5, 5, 255, 240, 240, 240, 255,
            0, 0, 0, 128, 5, 5, 5, 255, 240, 240, 240, 255
        ], width: 3)
        let input = try #require(RasterFilter.Input(layer: source, selection: nil))
        let vertical = try #require(input.render(SeamCarving.filter, values: [0, 1])?.pdnPixels)
        #expect(vertical == Data([
            0, 0, 0, 128, 5, 5, 5, 255, 0, 0, 0, 0,
            0, 0, 0, 128, 5, 5, 5, 255, 0, 0, 0, 0
        ]))
        #expect(input.render(SeamCarving.filter, values: [1, 1])?.pdnPixels == source.pdnPixels)
        let selectAll = try #require(SelectionOutline(rect: CGRect(x: 0, y: 0, width: 3, height: 2)))
        let selected = try #require(RasterFilter.Input(layer: source, selection: selectAll))
        #expect(selected.render(SeamCarving.filter, values: [0, 1]) == nil)
    }

    @Test func proceduralRenderersDrawAndRespondToTheirControls() throws {
        let blank = try layer(Array(repeating: 0, count: 48 * 48 * 4), width: 48)
        let input = try #require(RasterFilter.Input(layer: blank, selection: nil))
        for filter in RasterFilter.boltBaitRenderEffects where filter.category != "Photo" {
            var values = filter.controls.map(\.initial)
            let original = try #require(input.render(filter, values: values)?.pdnPixels, Comment(rawValue: filter.title))
            #expect(original != blank.pdnPixels, Comment(rawValue: filter.title))
            values[0] = values[0] == filter.controls[0].range.lowerBound
                ? filter.controls[0].range.upperBound : filter.controls[0].range.lowerBound
            #expect(input.render(filter, values: values)?.pdnPixels != original, Comment(rawValue: filter.title))
        }
    }

    @Test func photoAndAdjustmentEffectsRespondToSettings() throws {
        let source = try layer((0..<(32 * 24)).flatMap { index -> [UInt8] in
            let row = index / 32, col = index % 32
            return row == 10 && col == 15 ? [255, 255, 255, 255]
                : [UInt8((row * 4 + col * 9) % 200), UInt8((col * 5 + row * 2) % 200), UInt8(row * 7), 255]
        }, width: 32)
        let input = try #require(RasterFilter.Input(layer: source, selection: nil))
        let effects = RasterFilter.boltBaitAdjustments + RasterFilter.boltBaitPhotoEffects
            + RasterFilter.boltBaitRenderEffects.filter { $0.category == "Photo" }
        for filter in effects {
            let settings = filter.controls.map(\.initial)
            let result = try #require(input.render(filter, values: settings)?.pdnPixels, Comment(rawValue: filter.title))
            // Both unsharp masks and Dream may already change pixels at defaults. Use a neutral setting for those.
            var alternate = settings
            switch filter.title {
            case "Sharpen Classic", "Sharpen Landscape": alternate[1] = 0
            case "Hue / Sat+": alternate[2] = 90
            case "Vignette Plus": alternate[3] = 0
            case "Remove Dust": alternate[2] = 1
            case "Level Horizon / Plumb Bob": alternate[3] = 28
            default:
                alternate[0] = settings[0] == filter.controls[0].range.lowerBound
                    ? filter.controls[0].range.upperBound : filter.controls[0].range.lowerBound
            }
            #expect(input.render(filter, values: alternate)?.pdnPixels != result, Comment(rawValue: filter.title))
        }
    }
}
