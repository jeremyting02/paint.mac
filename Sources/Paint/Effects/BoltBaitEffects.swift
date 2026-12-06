import CoreGraphics
import Foundation

extension RasterFilter {
    static let transparencyAdjustment = transparencyAdjustment(fill: nil)

    static func transparencyAdjustment(fill: CGColor?) -> Self {
        let channels = fill?.components ?? [1, 1, 1, 1]
        return point("Transparency", [
            .init("Opacity Change", -100...100, 0),
            .init("Transparent Pixels", choices: ["Ignore", "Include"])
        ]) { pixel, values in
            let change = values[0] / 100
            guard change != 0, pixel.w > 0 || values[1] == 1 else { return pixel }
            var result = pixel
            if pixel.w == 0, change > 0, channels.count == 4 {
                result = Pixel(channels[0], channels[1], channels[2], 0)
            }
            result.w += change * (change < 0 ? pixel.w : 1 - pixel.w)
            return result
        }
    }

    static let boltBaitEffects: [Self] = [
        point("Switch Alpha to Gray", category: "Object", [
            .init("Invert Mask", choices: ["Off", "On"])
        ]) { pixel, values in
            let gray = values[0] == 0 ? pixel.w : 1 - pixel.w
            return Pixel(gray, gray, gray, 1)
        },
        point("Switch Gray to Alpha", category: "Object", [
            .init("Remove", choices: ["White", "Black"])
        ]) { pixel, values in
            let gray = luminance(pixel)
            return values[0] == 0 ? Pixel(0, 0, 0, pixel.w * (1 - gray)) : Pixel(1, 1, 1, pixel.w * gray)
        },
        selectionFlip(horizontal: true),
        selectionFlip(horizontal: false),
        renderOverlay("Grid / Checkerboard", category: "Render", [
            .init("Pattern", choices: ["Grid", "Checkerboard"]),
            .init("Cell Size", 2...1000, 16), .init("Line Width", 1...100, 1),
            .init("Foreground", color: 0xff000000), .init("Background", color: 0xffffffff)
        ]) { context, bounds, values in
            let cell = values[1], line = min(cell, values[2])
            let foreground = effectColor(values[3]), background = effectColor(values[4])
            if values[0] == 0 {
                context.setFillColor(foreground)
                for x in stride(from: bounds.minX, to: bounds.maxX, by: cell) {
                    context.fill(CGRect(x: x, y: bounds.minY, width: line, height: bounds.height))
                }
                for y in stride(from: bounds.maxY, to: bounds.minY, by: -cell) {
                    context.fill(CGRect(x: bounds.minX, y: y - line, width: bounds.width, height: line))
                }
            } else {
                for (row, y) in stride(from: bounds.maxY, to: bounds.minY, by: -cell).enumerated() {
                    for (column, x) in stride(from: bounds.minX, to: bounds.maxX, by: cell).enumerated() {
                        context.setFillColor((row + column).isMultiple(of: 2) ? foreground : background)
                        context.fill(CGRect(x: x, y: y - cell, width: cell, height: cell))
                    }
                }
            }
        },
        Self("Floyd–Steinberg Dithering", category: "Stylize", [
            .init("Levels per Channel", 2...16, 2)
        ], renderSelected: { source, width, height, mask, values, cancelled in
            diffuseColorError(source, width: width, height: height, mask: mask, levels: values[0] - 1,
                              cancelled: cancelled)
        })
    ]

    private static func selectionFlip(horizontal: Bool) -> Self {
        Self(horizontal ? "Flip Horizontal" : "Flip Vertical", renderSelected: {
            source, width, height, mask, _, cancelled in
            var left = 0, right = width - 1, top = 0, bottom = height - 1
            if let mask {
                left = width
                right = -1
                top = height
                bottom = -1
                for y in 0..<height {
                    if cancelled() { return nil }
                    for x in 0..<width where mask[y * width + x] != 0 {
                        left = min(left, x)
                        right = max(right, x)
                        top = min(top, y)
                        bottom = max(bottom, y)
                    }
                }
            }
            guard left <= right, top <= bottom else { return source }
            var result = source
            let completed = result.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
                source.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
                    for y in top...bottom {
                        if cancelled() { return false }
                        for x in left...right {
                            guard mask?[y * width + x] != 0 else { continue }
                            let sx = horizontal ? left + right - x : x
                            let sy = horizontal ? y : top + bottom - y
                            let sample = input.loadUnaligned(fromByteOffset: (sy * width + sx) * 4, as: UInt32.self)
                            output.storeBytes(of: sample, toByteOffset: (y * width + x) * 4, as: UInt32.self)
                        }
                    }
                    return true
                }
            }
            return completed ? result : nil
        })
    }

    private static func diffuseColorError(_ source: Data, width: Int, height: Int, mask: Data?, levels: Double,
                                          cancelled: () -> Bool) -> Data? {
        var current = [SIMD3<Double>](repeating: .zero, count: width + 2)
        var next = current
        var result = source
        let completed = result.withUnsafeMutableBytes { (pixels: UnsafeMutableRawBufferPointer) in
            for y in 0..<height {
                if cancelled() { return false }
                for x in 0..<width {
                    let pixel = y * width + x
                    let offset = pixel * 4
                    guard mask?[pixel] != 0, pixels[offset + 3] != 0 else { continue }
                    let column = x + 1
                    var error = SIMD3<Double>.zero
                    for channel in 0..<3 {
                        let value = min(255, max(0, Double(pixels[offset + channel]) + current[column][channel]))
                        let quantized = (value * levels / 255).rounded() * 255 / levels
                        pixels[offset + channel] = UInt8(quantized.rounded())
                        error[channel] = value - quantized
                    }
                    current[column + 1] += error * (7.0 / 16)
                    next[column - 1] += error * (3.0 / 16)
                    next[column] += error * (5.0 / 16)
                    next[column + 1] += error * (1.0 / 16)
                }
                swap(&current, &next)
                for x in next.indices { next[x] = .zero }
            }
            return true
        }
        return completed ? result : nil
    }
}
