import CoreImage

extension RasterFilter {
    static let boltBaitAdjustments: [Self] = [
        point("Black and White Plus", [
            .init("Method", choices: ["Luminance", "Average", "Lightness", "Red", "Green", "Blue"]),
            .init("Brightness", -100...100, 0), .init("Contrast", -100...100, 0)
        ]) { pixel, values in
            let largest = max(pixel.x, pixel.y, pixel.z), smallest = min(pixel.x, pixel.y, pixel.z)
            let gray: Double
            switch Int(values[0]) {
            case 1: gray = (pixel.x + pixel.y + pixel.z) / 3
            case 2: gray = (largest + smallest) / 2
            case 3: gray = pixel.x
            case 4: gray = pixel.y
            case 5: gray = pixel.z
            default: gray = luminance(pixel)
            }
            let adjusted = (gray - 0.5) * contrastMultiplier(values[2]) + 0.5 + values[1] / 100
            return Pixel(adjusted, adjusted, adjusted, pixel.w)
        },
        point("Color Balance", [
            .init("Cyan / Red", -100...100, 0), .init("Magenta / Green", -100...100, 0),
            .init("Yellow / Blue", -100...100, 0),
            .init("Tonal Range", choices: ["All", "Shadows", "Midtones", "Highlights"])
        ]) { pixel, values in
            let light = luminance(pixel)
            let weight: Double
            switch Int(values[3]) {
            case 1: weight = 1 - light
            case 2: weight = 1 - abs(light * 2 - 1)
            case 3: weight = light
            default: weight = 1
            }
            return pixel + Pixel(values[0], values[1], values[2], 0) * (weight / 100)
        },
        combined("Combined Adjustments"),
        point("Hue / Sat+", [
            .init("Target Hue", 0...359, 0), .init("Hue Range", 0...180, 180),
            .init("Hue Shift", -180...180, 0), .init("Saturation", 0...200, 100),
            .init("Lightness", -100...100, 0)
        ]) { pixel, values in
            let hsl = toHSL(pixel)
            let distance = abs(hsl.x * 360 - values[0])
            guard min(distance, 360 - distance) <= values[1] else { return pixel }
            return shiftHSL(hsl, hue: values[2], saturation: values[3], lightness: values[4], alpha: pixel.w)
        }
    ]

    static let boltBaitPhotoEffects: [Self] = [
        combined("Photo Adjustments", category: "Photo"),
        coreImage("Dream", category: "Artistic", [.init("Focus", 2...100, 12)]) { image, values in
            let blurred = image.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [
                kCIInputRadiusKey: values[0] / 3
            ]).cropped(to: image.extent)
            return blurred.applyingFilter("CIDarkenBlendMode", parameters: [kCIInputBackgroundImageKey: image])
        },
        paintEffect("Oil Paint+", pastel: false),
        paintEffect("Pastel", pastel: true),
        Self("Gaussian Blur+", category: "Blurs", [
            .init("Radius", 0...100, 4),
            .init("Channel", choices: ["RGB", "Red", "Green", "Blue", "Alpha", "RGBA"]),
            .init("Blend", 0...100, 100)
        ]) { source, width, height, space, _, values, cancelled in
            let radius = Int(values[0])
            guard radius > 0, values[2] > 0 else { return source }
            let channel = Int(values[1])
            let blurred = gaussianBlur(source, width: width, height: height, radius: radius,
                                       colorSpace: space, isCancelled: cancelled)
            guard !cancelled(), let blurred else { return nil }
            let affected: [Int]
            switch channel {
            case 0: affected = [0, 1, 2]
            case 1: affected = [2]
            case 2: affected = [1]
            case 3: affected = [0]
            case 4: affected = [3]
            default: affected = [0, 1, 2, 3]
            }
            return blendChannels(source, with: blurred, channels: affected, amount: values[2] / 100,
                                 isCancelled: cancelled)
        },
        sharpen("Sharpen Classic", landscape: false),
        sharpen("Sharpen Landscape", landscape: true),
        coreImage("Vignette Plus", category: "Photo", [
            .init("Color", color: 0xff000000), .init("Radius", 5...150, 65),
            .init("Softness", 1...100, 60), .init("Opacity", 0...100, 75),
            .init("Center X", 0...100, 50), .init("Center Y", 0...100, 50)
        ]) { image, values in
            let extent = image.extent, word = UInt32(values[0])
            let rgba = [16, 8, 0, 24].map { CGFloat((word >> $0) & 255) / 255 }
            let center = CIVector(x: extent.minX + extent.width * values[4] / 100,
                                  y: extent.maxY - extent.height * values[5] / 100)
            let edge = hypot(extent.width, extent.height) * values[1] / 200
            let gradient = CIFilter(name: "CIRadialGradient", parameters: [
                kCIInputCenterKey: center, "inputRadius0": edge * (1 - values[2] / 100), "inputRadius1": edge,
                "inputColor0": CIColor(red: rgba[0], green: rgba[1], blue: rgba[2], alpha: 0),
                "inputColor1": CIColor(red: rgba[0], green: rgba[1], blue: rgba[2], alpha: rgba[3] * values[3] / 100)
            ])?.outputImage
            return gradient?.cropped(to: extent).composited(over: image) ?? image
        },
        coreImage("Edge Detect Classic", category: "Stylize", [.init("Angle", 0...360, 45)]) { image, values in
            let angle = values[0] * .pi / 180
            let x = cos(angle), y = sin(angle)
            let weights: [CGFloat] = [-x - y, -2 * y, x - y, -2 * x, 0, 2 * x, -x + y, 2 * y, x + y]
            return image.clampedToExtent().applyingFilter("CIConvolutionRGB3X3", parameters: [
                "inputWeights": CIVector(values: weights, count: 9), "inputBias": 0.5
            ])
        },
        Self("Remove Dust", category: "Photo", [
            .init("Radius", 1...3, 1), .init("Threshold", 1...100, 25),
            .init("Dust", choices: ["Light", "Dark", "Both"])
        ]) { source, width, height, values, cancelled in
            let radius = Int(values[0])
            let threshold = Int((values[1] * 2.55).rounded())
            var output = source
            for y in 0..<height {
                if cancelled() { return nil }
                for x in 0..<width {
                    let offset = (y * width + x) * 4
                    guard source[offset + 3] > 0 else { continue }
                    var neighbors: [(light: Int, offset: Int)] = []
                    for row in max(0, y - radius)...min(height - 1, y + radius) {
                        for column in max(0, x - radius)...min(width - 1, x + radius) {
                            let neighbor = (row * width + column) * 4
                            if neighbor != offset, source[neighbor + 3] > 0 {
                                neighbors.append((integerLuma(source, at: neighbor), neighbor))
                            }
                        }
                    }
                    guard !neighbors.isEmpty else { continue }
                    neighbors.sort { $0.light < $1.light }
                    let median = neighbors[neighbors.count / 2]
                    let difference = integerLuma(source, at: offset) - median.light
                    guard (difference >= threshold && values[2] != 1)
                        || (difference <= -threshold && values[2] != 0) else { continue }
                    for channel in 0..<3 { output[offset + channel] = source[median.offset + channel] }
                }
            }
            return output
        }
    ]

    private static func contrastMultiplier(_ value: Double) -> Double {
        (100 + value) / max(1, 100 - value)
    }

    private static func combined(_ title: String, category: String? = nil) -> Self {
        var controls: [Control] = [
            .init("Brightness", -100...100, 0), .init("Contrast", -100...100, 0),
            .init("Hue", -180...180, 0), .init("Saturation", 0...200, 100), .init("Lightness", -100...100, 0),
            .init("Temperature", -100...100, 0), .init("Tint", -100...100, 0),
            .init("Black and White", choices: ["Off", "On"])
        ]
        if category == "Photo" {
            controls += [.init("Exposure", -4...4, 0, step: 0.1), .init("Shadows", -100...100, 0),
                         .init("Highlights", -100...100, 0)]
        }
        return point(title, category: category, controls) { pixel, values in
            let brightness = values[0] / 100
            let contrast = contrastMultiplier(values[1])
            var adjusted = (pixel - 0.5) * contrast + 0.5 + brightness
            if values.count > 8 {
                let exposed = adjusted * pow(2, values[8])
                let level = min(1, max(0, luminance(exposed)))
                let shadows = (1 - level) * (1 - level) * values[9] / 100
                let highlights = level * level * values[10] / 100
                adjusted = exposed + shadows + highlights
            }
            var result = shiftHSL(toHSL(adjusted), hue: values[2], saturation: values[3],
                                  lightness: values[4], alpha: pixel.w)
            result += Pixel(values[5], values[6], -values[5], 0) / 300
            if values[7] == 1 {
                let gray = luminance(result)
                return Pixel(gray, gray, gray, result.w)
            }
            return result
        }
    }

    private static func toHSL(_ pixel: Pixel) -> SIMD3<Double> {
        let r = min(1, max(0, pixel.x)), g = min(1, max(0, pixel.y)), b = min(1, max(0, pixel.z))
        let high = max(r, g, b), low = min(r, g, b), span = high - low
        let light = (high + low) / 2
        guard span > 0 else { return SIMD3(0, 0, light) }
        let sector = high == r ? (g - b) / span : high == g ? 2 + (b - r) / span : 4 + (r - g) / span
        return SIMD3((sector / 6 + 1).truncatingRemainder(dividingBy: 1), span / max(span, 1 - abs(2 * light - 1)), light)
    }

    private static func shiftHSL(_ hsl: SIMD3<Double>, hue: Double, saturation: Double,
                                 lightness: Double, alpha: Double) -> Pixel {
        let h = (hsl.x + hue / 360 + 1).truncatingRemainder(dividingBy: 1)
        let l = hsl.z + lightness / 100 * (lightness < 0 ? hsl.z : 1 - hsl.z)
        let chroma = (1 - abs(2 * l - 1)) * min(1, hsl.y * saturation / 100)
        let sector = h * 6
        let x = chroma * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1))
        let components: SIMD3<Double>
        switch Int(sector) {
        case 0: components = SIMD3(chroma, x, 0)
        case 1: components = SIMD3(x, chroma, 0)
        case 2: components = SIMD3(0, chroma, x)
        case 3: components = SIMD3(0, x, chroma)
        case 4: components = SIMD3(x, 0, chroma)
        default: components = SIMD3(chroma, 0, x)
        }
        let rgb = components + (l - chroma / 2)
        return Pixel(rgb.x, rgb.y, rgb.z, alpha)
    }

    private static func paintEffect(_ title: String, pastel: Bool) -> Self {
        Self(title, category: "Artistic", [
            .init("Brush Size", 1...24, 4), .init("Coarseness", 2...64, 20),
            .init(pastel ? "Paper Tone" : "Blend", 0...100, pastel ? 25 : 100)
        ]) { source, width, height, values, cancelled in
            guard let painted = oilPaint(source, width: width, height: height, radius: Int(values[0]),
                                         buckets: Int(values[1]), isCancelled: cancelled) else { return nil }
            if !pastel {
                return blendChannels(source, with: painted, channels: [0, 1, 2], amount: values[2] / 100,
                                     isCancelled: cancelled)
            }
            let tint = [227.0, 247.0, 255.0]
            let amount = values[2] / 100
            var result = painted
            for offset in stride(from: 0, to: painted.count, by: 4) {
                if offset & 0xffff == 0, cancelled() { return nil }
                guard painted[offset + 3] > 0 else { continue }
                for channel in 0..<3 {
                    let index = offset + channel
                    let sample = Double(painted[index])
                    result[index] = UInt8((sample + (tint[channel] - sample) * amount).rounded())
                }
            }
            return result
        }
    }

    private static func sharpen(_ title: String, landscape: Bool) -> Self {
        Self(title, category: "Photo", [
            .init("Radius", 1...20, landscape ? 3 : 2), .init("Strength", 0...200, landscape ? 85 : 100)
        ]) { source, width, height, space, _, values, cancelled in
            guard values[1] > 0 else { return source }
            guard let blurred = gaussianBlur(source, width: width, height: height, radius: Int(values[0]),
                                             colorSpace: space, isCancelled: cancelled) else { return nil }
            return blendChannels(source, with: blurred, channels: [0, 1, 2], amount: -values[1] / 100,
                                 isCancelled: cancelled)
        }
    }

    private static func blendChannels(_ source: Data, with other: Data, channels: [Int], amount: Double,
                                      isCancelled: () -> Bool) -> Data? {
        var result = source
        for offset in stride(from: 0, to: source.count, by: 4) {
            if offset & 0xffff == 0, isCancelled() { return nil }
            for channel in channels {
                let index = offset + channel
                let original = Double(source[index])
                let value = original + (Double(other[index]) - original) * amount
                result[index] = UInt8(clamping: Int(value.rounded()))
            }
        }
        return result
    }

    private static func integerLuma(_ pixels: Data, at offset: Int) -> Int {
        (19 * Int(pixels[offset]) + 183 * Int(pixels[offset + 1]) + 54 * Int(pixels[offset + 2]) + 128) / 256
    }

    private static func gaussianBlur(_ source: Data, width: Int, height: Int, radius: Int, colorSpace: CGColorSpace,
                                     isCancelled: () -> Bool) -> Data? {
        guard !isCancelled() else { return nil }
        return renderCoreImage(source, width: width, height: height, colorSpace: colorSpace) { image in
            image.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: Double(radius)])
        }
    }
}
