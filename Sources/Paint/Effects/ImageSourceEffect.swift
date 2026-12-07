import CoreGraphics
import Foundation

enum ImageSourceEffect: Int, CaseIterable {
    case fillClipboard, fillFile, applyAlphaMask, pasteAlpha

    var title: String {
        switch self {
        case .fillClipboard: "From Clipboard"
        case .fillFile: "From File"
        case .applyAlphaMask: "Apply Alpha Mask"
        case .pasteAlpha: "Paste Alpha"
        }
    }

    var category: String {
        switch self {
        case .fillClipboard, .fillFile: "Fill"
        case .applyAlphaMask, .pasteAlpha: "Object"
        }
    }

    struct Source {
        let image: CGImage
        let name: String
    }

    func filter(sources: [Source]) -> RasterFilter? {
        guard !sources.isEmpty else { return nil }
        return makeFilter(sources: sources)
    }

    static func repeatMask(_ source: Source, values: [Double]) -> (filter: RasterFilter, values: [Double]) {
        (applyAlphaMask.makeFilter(sources: [source]), [0] + values.dropFirst())
    }

    private func makeFilter(sources: [Source]) -> RasterFilter {
        let tiled = self == .fillFile || self == .fillClipboard
        let chooseLayer = self == .applyAlphaMask
        var controls: [RasterFilter.Control] = []
        if chooseLayer { controls.append(.init("Mask Layer", choices: sources.map(\.name))) }
        if !tiled {
            controls += [
                .init("Mask Channel", choices: ["Grayscale", "Alpha"]),
                .init("Combine", choices: ["Replace", "Multiply", "Minimum", "Maximum"]),
                .init("Invert Mask", choices: ["Off", "On"])
            ]
        }
        if !chooseLayer {
            controls += [
                .init("Zoom", 10...400, 100),
                .init("Offset X", -4096...4096, 0),
                .init("Offset Y", -4096...4096, 0)
            ]
        }
        return RasterFilter(title, category: category, controls) { source, width, height, space, _, values, cancelled in
            let image = sources[chooseLayer ? Int(values[0]) : 0].image
            guard !cancelled(), let texture = BGRA8.pixels(from: image, in: space) else { return nil }
            let offset = chooseLayer ? 1 : 0
            let zoomIndex = tiled ? 0 : 3
            let scale = chooseLayer ? 1 : values[zoomIndex] / 100
            let dx = chooseLayer ? 0 : Int(values[zoomIndex + 1])
            let dy = chooseLayer ? 0 : Int(values[zoomIndex + 2])
            var result = source
            let completed = result.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
                texture.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
                    for y in 0..<height {
                        if cancelled() { return false }
                        let sy = Int(floor(Double(y - dy) / scale))
                        for x in 0..<width {
                            let sx = Int(floor(Double(x - dx) / scale))
                            let to = (y * width + x) * 4
                            if tiled {
                                let tx = (sx % image.width + image.width) % image.width
                                let ty = (sy % image.height + image.height) % image.height
                                let pixel = input.loadUnaligned(fromByteOffset: (ty * image.width + tx) * 4,
                                                                as: SIMD4<UInt8>.self)
                                output.storeBytes(of: pixel, toByteOffset: to, as: SIMD4<UInt8>.self)
                                continue
                            }
                            guard (0..<image.width).contains(sx), (0..<image.height).contains(sy) else { continue }
                            let from = (sy * image.width + sx) * 4
                            let gray = Double(input[from]) * 0.0722 + Double(input[from + 1]) * 0.7152
                                + Double(input[from + 2]) * 0.2126
                            var mask = values[offset] == 0 ? Int(gray.rounded()) : Int(input[from + 3])
                            if values[offset + 2] == 1 { mask = 255 - mask }
                            let alpha = Int(output[to + 3])
                            switch Int(values[offset + 1]) {
                            case 1: mask = (alpha * mask + 127) / 255
                            case 2: mask = min(alpha, mask)
                            case 3: mask = max(alpha, mask)
                            default: break
                            }
                            output[to + 3] = UInt8(mask)
                        }
                    }
                    return true
                }
            }
            return completed ? result : nil
        }
    }
}
