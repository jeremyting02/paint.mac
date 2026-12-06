import Accelerate
import CoreGraphics
import Foundation

extension RasterFilter {
    static let boltBaitEdgeEffects: [Self] = [
        .edge("Outline Object", .outline, selection: false),
        .edge("Feather Object", .feather, selection: false),
        .edge("Inner Shadow", .innerShadow, selection: false),
        .edge("Bevel Object", .bevel, selection: false),
        .edge("Drop Shadow Plus", .dropShadow, selection: false),
        .edge("Outline Selection", .outline, selection: true),
        .edge("Feather Selection", .feather, selection: true),
        .edge("Inner Shadow", .innerShadow, selection: true),
        .edge("Bevel Selection", .bevel, selection: true),
        .edge("Blur Selection Edge", .blur, selection: true)
    ]

    private enum EdgeStyle {
        case outline, feather, innerShadow, bevel, dropShadow, blur

        var controls: [Control] {
            var controls: [Control] = [self == .dropShadow ? .init("Blur Radius", 0...100, 4) : .init("Radius", 1...100, 4)]
            switch self {
            case .outline, .dropShadow, .innerShadow:
                controls += [.init("Color", color: 0xff000000), .init("Opacity", 0...100, 100)]
            case .bevel:
                controls += [.init("Light Angle", 0...360, 135), .init("Strength", 0...100, 65),
                             .init("Edge", choices: ["Soft", "Hard"])]
            case .feather, .blur:
                break
            }
            if self == .dropShadow || self == .innerShadow {
                controls += [.init("Offset X", -200...200, 4), .init("Offset Y", -200...200, 4)]
            }
            if self == .outline { controls.append(.init("Softness", 0...50, 0)) }
            if self == .dropShadow { controls.append(.init("Spread", 0...50, 0)) }
            return controls
        }

        var usesColor: Bool { self == .outline || self == .innerShadow || self == .dropShadow }
    }

    private static func edge(_ title: String, _ style: EdgeStyle, selection: Bool) -> Self {
        Self(title, category: selection ? "Selection" : "Object", style.controls,
             clipsToSelection: !(selection && style == .outline)) {
            source, width, height, colorSpace, mask, values, cancelled in
            let radius = Int(values[0])
            let shape: AlphaField
            if selection {
                shape = AlphaField(bytes: mask ?? Data(repeating: 255, count: width * height), width: width, height: height)
            } else {
                guard let alpha = AlphaField(pixels: source, width: width, height: height, cancelled: cancelled) else { return nil }
                shape = alpha
            }
            let softened: AlphaField?
            switch style {
            case .outline:
                softened = shape.filtered(radius: radius, dilate: true)?.filtered(radius: Int(values[3]))
            case .dropShadow:
                softened = shape.filtered(radius: Int(values[5]), dilate: true)?.filtered(radius: radius)
            case .bevel where values[3] == 1:
                softened = shape
            default:
                softened = shape.filtered(radius: radius)
            }
            guard !cancelled(), let softened else { return nil }

            let blurredPixels: Data?
            if style == .blur {
                let transfer = LinearEffectTransfer(colorSpace: colorSpace, sampleExponent: 1)
                guard let blur = SquareBlurEffect.blur(source, width: width, height: height,
                                                       radius: radius, transfer: transfer, isCancelled: cancelled) else { return nil }
                blurredPixels = blur
            } else {
                blurredPixels = nil
            }

            var color = SIMD4<UInt8>.zero
            var strength = 0
            if style.usesColor {
                let argb = UInt32(values[1])
                let rgba = [16, 8, 0, 24].map { CGFloat((argb >> $0) & 255) / 255 }
                let srgb = CGColor(colorSpace: BGRA8.sRGB, components: rgba)
                let channels = srgb?.converted(to: colorSpace, intent: .defaultIntent, options: nil)?.components ?? rgba
                color = SIMD4(UInt8((min(1, max(0, channels[2])) * 255).rounded()),
                              UInt8((min(1, max(0, channels[1])) * 255).rounded()),
                              UInt8((min(1, max(0, channels[0])) * 255).rounded()), 255)
                strength = Int((rgba[3] * values[2] * 2.55).rounded())
            }

            var dx = 0, dy = 0
            if style == .innerShadow || style == .dropShadow {
                dx = Int(values[3])
                dy = Int(values[4])
            } else if style == .bevel {
                let angle = values[1] * .pi / 180
                dx = Int((cos(angle) * Double(radius)).rounded())
                dy = Int((-sin(angle) * Double(radius)).rounded())
                strength = Int((values[2] * 2.55).rounded())
            }

            var result = source
            let complete = result.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
                for y in 0..<height {
                    if cancelled() { return false }
                    for x in 0..<width {
                        let pixel = y * width + x
                        let offset = pixel * 4
                        let alpha = Int(output[offset + 3])
                        let coverage = Int(shape.bytes[pixel])
                        let soft = Int(softened.bytes[pixel])
                        switch style {
                        case .outline, .dropShadow:
                            let edge = style == .outline ? max(0, soft - coverage) : softened.at(x - dx, y - dy)
                            let shade = (edge * strength + 127) / 255
                            guard shade > 0 else { continue }
                            if selection {
                                BGRA8.overwrite(color, coverage: shade, pixel: offset, in: output)
                            } else {
                                // The original pixel sits over the new shadow or outline.
                                let background = shade * (255 - alpha)
                                let foreground = alpha * 255
                                let total = background + foreground
                                for channel in 0..<3 {
                                    let value = Int(color[channel]) * background + Int(output[offset + channel]) * foreground
                                    output[offset + channel] = UInt8((value + total / 2) / total)
                                }
                                output[offset + 3] = UInt8((total + 127) / 255)
                            }
                        case .feather:
                            let weight = max(0, 2 * soft - 255)
                            output[offset + 3] = UInt8((alpha * weight + 127) / 255)
                        case .innerShadow, .bevel:
                            guard coverage > 0, alpha > 0 else { continue }
                            let shade = style == .innerShadow ? 255 - softened.at(x - dx, y - dy)
                                : softened.at(x + dx, y + dy) - softened.at(x - dx, y - dy)
                            let weight = (abs(shade) * strength + 127) / 255
                            for channel in 0..<3 {
                                let tint = style == .innerShadow ? Int(color[channel]) : shade > 0 ? 0 : 255
                                let value = Int(output[offset + channel]) * (255 - weight) + tint * weight
                                output[offset + channel] = UInt8((value + 127) / 255)
                            }
                        case .blur:
                            guard let blurredPixels else { continue }
                            let weight = max(0, 255 - 2 * abs(soft - 128))
                            let sample = SIMD4(blurredPixels[offset], blurredPixels[offset + 1],
                                               blurredPixels[offset + 2], blurredPixels[offset + 3])
                            BGRA8.overwrite(sample, coverage: weight, pixel: offset, in: output)
                        }
                    }
                }
                return true
            }
            return complete ? result : nil
        }
    }
}

private struct AlphaField {
    let bytes: Data
    let width: Int
    let height: Int

    init(bytes: Data, width: Int, height: Int) {
        self.bytes = bytes
        self.width = width
        self.height = height
    }

    init?(pixels: Data, width: Int, height: Int, cancelled: () -> Bool) {
        var alpha = Data(count: width * height)
        let complete = alpha.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
            pixels.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
                for index in output.indices {
                    if index.isMultiple(of: 16384), cancelled() { return false }
                    output[index] = source[index * 4 + 3]
                }
                return true
            }
        }
        guard complete else { return nil }
        self.init(bytes: alpha, width: width, height: height)
    }

    func at(_ x: Int, _ y: Int) -> Int {
        guard (0..<width).contains(x), (0..<height).contains(y) else { return 0 }
        return Int(bytes[y * width + x])
    }

    func filtered(radius: Int, dilate: Bool = false) -> Self? {
        guard radius > 0 else { return self }
        let side = 2 * radius + 1
        var output = Data(count: bytes.count)
        let status = output.withUnsafeMutableBytes { destination in
            bytes.withUnsafeBytes { source in
                var input = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: source.baseAddress),
                                          height: UInt(height), width: UInt(width), rowBytes: width)
                var result = vImage_Buffer(data: destination.baseAddress,
                                           height: UInt(height), width: UInt(width), rowBytes: width)
                if dilate {
                    return vImageMax_Planar8(&input, &result, nil, 0, 0, UInt(side), UInt(side),
                                             vImage_Flags(kvImageNoFlags))
                }
                return vImageBoxConvolve_Planar8(&input, &result, nil, 0, 0, UInt32(side), UInt32(side), 0,
                                               vImage_Flags(kvImageBackgroundColorFill))
            }
        }
        guard status == kvImageNoError else { return nil }
        return Self(bytes: output, width: width, height: height)
    }
}
