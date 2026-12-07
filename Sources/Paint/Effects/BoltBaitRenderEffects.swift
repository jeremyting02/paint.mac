import CoreImage
import CoreText

extension RasterFilter {
    static let boltBaitRenderEffects: [Self] = [
        renderOverlay("Polygon / Stars", category: "Render", [
            .init("Shape", choices: ["Polygon", "Star"]), .init("Points", 3...64, 5),
            .init("Size", 1...100, 80), .init("Star Inset", 5...95, 45), .init("Rotation", -180...180, 0),
            .init("Fill", color: 0xff000000), .init("Stroke", color: 0xff000000), .init("Stroke Width", 0...100, 0)
        ]) { context, bounds, values in
            let radius = min(bounds.width, bounds.height) * values[2] / 200
            let star = values[0] == 1
            let count = Int(values[1]) * (star ? 2 : 1)
            let path = CGMutablePath()
            for index in 0..<count {
                let distance = star && !index.isMultiple(of: 2) ? radius * values[3] / 100 : radius
                let angle = .pi / 2 - values[4] * .pi / 180 + Double(index) / Double(count) * 2 * .pi
                let point = CGPoint(x: bounds.midX + cos(angle) * distance, y: bounds.midY + sin(angle) * distance)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
            context.setFillColor(effectColor(values[5]))
            context.addPath(path)
            context.fillPath()
            if values[7] > 0 {
                context.setLineJoin(.round)
                context.setLineWidth(values[7])
                context.setStrokeColor(effectColor(values[6]))
                context.addPath(path)
                context.strokePath()
            }
        },
        renderOverlay("Gradients", category: "Render", [
            .init("Start Hue", 0...359, 0), .init("End Hue", 0...360, 360),
            .init("Saturation", 0...100, 100), .init("Value", 0...100, 100),
            .init("Direction", choices: ["Horizontal", "Vertical", "Diagonal", "Radial"])
        ]) { context, bounds, values in
            let colors = (0...24).map { stop -> CGColor in
                let hue = (values[0] + (values[1] - values[0]) * Double(stop) / 24) / 360
                let components = WorkspaceColor.hsvComponents(hue: hue.truncatingRemainder(dividingBy: 1),
                                                               saturation: values[2] / 100, value: values[3] / 100)
                return CGColor(srgbRed: components.red, green: components.green, blue: components.blue, alpha: 1)
            }
            guard let gradient = CGGradient(colorsSpace: BGRA8.sRGB, colors: colors as CFArray, locations: nil) else { return }
            if values[4] == 3 {
                let center = CGPoint(x: bounds.midX, y: bounds.midY)
                let radius = hypot(bounds.width, bounds.height) / 2
                context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center,
                                           endRadius: radius, options: [.drawsAfterEndLocation])
            } else {
                let start = CGPoint(x: bounds.minX, y: bounds.maxY)
                let end: CGPoint
                switch Int(values[4]) {
                case 1: end = CGPoint(x: bounds.minX, y: bounds.minY)
                case 2: end = CGPoint(x: bounds.maxX, y: bounds.minY)
                default: end = CGPoint(x: bounds.maxX, y: bounds.maxY)
                }
                context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsAfterEndLocation])
            }
        },
        renderOverlay("Complementary Colors", category: "Color", [
            .init("Base Color", color: 0xff4080c0),
            .init("Scheme", choices: ["Complementary", "Split Complementary", "Triadic", "Analogous"])
        ]) { context, bounds, values in
            let word = UInt32(values[0])
            let rgb = SIMD3(Double((word >> 16) & 255), Double((word >> 8) & 255), Double(word & 255)) / 255
            let light = max(rgb.x, rgb.y, rgb.z), span = light - min(rgb.x, rgb.y, rgb.z)
            let sigma = light == 0 ? 0 : span / light
            let hue: Double
            if span == 0 { hue = 0 }
            else if light == rgb.x { hue = (rgb.y - rgb.z) / span }
            else if light == rgb.y { hue = 2 + (rgb.z - rgb.x) / span }
            else { hue = 4 + (rgb.x - rgb.y) / span }
            let hsvHue = ((hue / 6 + 1).truncatingRemainder(dividingBy: 1)) * 360
            // Twelve traditional artist-wheel hues mapped to their display HSV angles.
            let wheel: [Double] = [0, 15, 30, 45, 60, 90, 120, 165, 220, 260, 280, 320, 360]
            let sector = wheel.indices.dropLast().last(where: { wheel[$0] <= hsvHue }) ?? 0
            let position = Double(sector) + (hsvHue - wheel[sector]) / (wheel[sector + 1] - wheel[sector])
            let offsets: [Double]
            switch Int(values[1]) {
            case 1: offsets = [0, 5, 7]
            case 2: offsets = [0, 4, 8]
            case 3: offsets = [0, 1, 11]
            default: offsets = [0, 6]
            }
            let width = bounds.width / Double(offsets.count)
            for (i, delta) in offsets.enumerated() {
                let target = (position + delta).truncatingRemainder(dividingBy: 12)
                let index = Int(target)
                let degrees = wheel[index] + (wheel[index + 1] - wheel[index]) * (target - Double(index))
                let color = WorkspaceColor.hsvComponents(hue: degrees / 360, saturation: sigma, value: light)
                context.setFillColor(sRGB(color.red, color.green, color.blue))
                let left = bounds.minX + (Double(i) * width).rounded()
                let right = bounds.minX + (Double(i + 1) * width).rounded()
                context.fill(CGRect(x: left, y: bounds.minY, width: right - left, height: bounds.height))
            }
        },
        calendarEffect,
        flameEffect,
        coreImage("Level Horizon / Plumb Bob", category: "Photo", [
            .init("Start X", 0...100, 5), .init("Start Y", 0...100, 65),
            .init("End X", 0...100, 95), .init("End Y", 0...100, 65),
            .init("Zoom", 50...200, 100), .init("Axis", choices: ["Automatic", "Horizontal", "Vertical"])
        ]) { image, values in
            let bounds = image.extent
            let dx = (values[2] - values[0]) * bounds.width
            let dy = (values[1] - values[3]) * bounds.height
            var angle = atan2(dy, dx).remainder(dividingBy: .pi)
            if (dx != 0 || dy != 0) && (values[5] == 2 || (values[5] == 0 && abs(angle) > .pi / 4)) {
                angle -= angle.sign == .minus ? -.pi / 2 : .pi / 2
            }
            let scale = values[4] / 100
            let transform = CGAffineTransform(translationX: bounds.midX, y: bounds.midY)
                .rotated(by: -angle).scaledBy(x: scale, y: scale)
                .translatedBy(x: -bounds.midX, y: -bounds.midY)
            return angle == 0 && scale == 1 ? image : image.transformed(by: transform)
        }
    ]

    static func renderOverlay(_ title: String, category: String, _ controls: [Control],
                              drawing: @escaping (CGContext, CGRect, [Double]) -> Void) -> Self {
        Self(title, category: category, controls) { source, width, height, space, mask, values, cancelled in
            guard let bounds = selectionBounds(mask, width: width, height: height, cancelled: cancelled) else {
                return cancelled() ? nil : source
            }
            guard let overlay = BGRA8.render(width: width, height: height, colorSpace: space, draw: { context in
                context.clip(to: bounds)
                drawing(context, bounds, values)
            }), !cancelled() else { return nil }
            var result = source
            LayerBlendMode.normal.composite(overlay, onto: &result, opacity: 255)
            return result
        }
    }

    static func effectColor(_ argb: Double) -> CGColor {
        let value = UInt32(argb)
        let rgba = [16, 8, 0, 24].map { CGFloat((value >> $0) & 255) / 255 }
        return CGColor(srgbRed: rgba[0], green: rgba[1], blue: rgba[2], alpha: rgba[3])
    }

    static func drawLabel(_ string: String, in context: CGContext, center: CGPoint, size: CGFloat,
                          width: CGFloat, fill: CGColor, outline: CGColor? = nil, outlineWidth: CGFloat = 0,
                          font: String = "Helvetica-Bold", gradientEnd: CGColor? = nil) {
        guard !string.isEmpty, width > 0 else { return }
        func line(size: CGFloat) -> CTLine {
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, size, nil),
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
            ]
            return CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        }
        var text = line(size: max(1, size))
        let initialWidth = CTLineGetTypographicBounds(text, nil, nil, nil)
        if initialWidth > width { text = line(size: max(1, size * width / initialWidth)) }
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let measured = CTLineGetTypographicBounds(text, &ascent, &descent, nil)
        let origin = CGPoint(x: center.x - measured / 2, y: center.y - (ascent - descent) / 2)
        context.saveGState()
        context.textMatrix = .identity
        if let outline, outlineWidth > 0 {
            context.setLineJoin(.round)
            context.setLineWidth(outlineWidth * 2)
            context.setStrokeColor(outline)
            context.setTextDrawingMode(.stroke)
            context.textPosition = origin
            CTLineDraw(text, context)
        }
        context.textPosition = origin
        if let gradientEnd, let gradient = CGGradient(colorsSpace: BGRA8.sRGB, colors: [fill, gradientEnd] as CFArray,
                                                       locations: nil) {
            context.setTextDrawingMode(.clip)
            CTLineDraw(text, context)
            context.drawLinearGradient(gradient, start: CGPoint(x: origin.x, y: origin.y + ascent),
                                       end: CGPoint(x: origin.x, y: origin.y - descent),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        } else {
            context.setFillColor(fill)
            context.setTextDrawingMode(.fill)
            CTLineDraw(text, context)
        }
        context.restoreGState()
    }

    private static func sRGB(_ red: Double, _ green: Double, _ blue: Double) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    private static let calendarEffect = renderOverlay("Calendar Creator", category: "Render", [
        .init("Month", 1...12, Double(Calendar.current.component(.month, from: Date()))),
        .init("Year", 1900...2300, Double(Calendar.current.component(.year, from: Date()))),
        .init("Week Starts", choices: ["Sunday", "Monday"]),
        .init("Text", color: 0xff202020), .init("Background", color: 0xfffafafa)
    ]) { context, bounds, values in
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: DateComponents(year: Int(values[1]), month: Int(values[0]), day: 1)),
              let days = calendar.range(of: .day, in: .month, for: date) else { return }
        let firstDay = Int(values[2]), weekday = calendar.component(.weekday, from: date)
        let leading = (weekday - 1 - firstDay + 7) % 7
        let rowHeight = bounds.height / 8
        let columnWidth = bounds.width / 7
        let foreground = effectColor(values[3])
        context.setFillColor(effectColor(values[4]))
        context.fill(bounds)
        let dateFormat = DateFormatter()
        dateFormat.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        drawLabel(dateFormat.string(from: date), in: context,
                  center: CGPoint(x: bounds.midX, y: bounds.maxY - rowHeight / 2),
                  size: rowHeight * 0.65, width: bounds.width * 0.95, fill: foreground)
        for column in 0..<7 {
            drawLabel(calendar.shortWeekdaySymbols[(column + firstDay) % 7], in: context,
                      center: CGPoint(x: bounds.minX + (Double(column) + 0.5) * columnWidth, y: bounds.maxY - rowHeight * 1.5),
                      size: rowHeight * 0.44, width: columnWidth * 0.9, fill: foreground)
        }
        for day in days {
            let index = leading + day - 1
            drawLabel(String(day), in: context, center: CGPoint(x: bounds.minX + (Double(index % 7) + 0.5) * columnWidth,
                                                               y: bounds.maxY - (Double(index / 7) + 2.5) * rowHeight),
                      size: rowHeight * 0.48, width: columnWidth * 0.9, fill: foreground)
        }
    }

    private static let flameEffect = Self("Flames", category: "Render", [
        .init("Height", 10...100, 70), .init("Density", 1...24, 7),
        .init("Seed", 0...65535, 0), .init("Opacity", 0...100, 100),
        .init("Base", choices: ["Canvas Edge", "Image Luminance"])
    ], renderSelected: { source, width, height, mask, values, cancelled in
        guard let bounds = selectionBounds(mask, width: width, height: height, cancelled: cancelled) else {
            return cancelled() ? nil : source
        }
        let top = Double(height) - bounds.maxY
        let rise = bounds.height * values[0] / 100
        let density = values[1], seed = values[2] * 0.731
        let opacity = values[3] / 100
        var output = source
        let completed = output.withUnsafeMutableBytes { (target: UnsafeMutableRawBufferPointer) in
            for y in Int(top)..<Int(top + bounds.height) {
                if cancelled() { return false }
                let distance = (top + bounds.height - Double(y) - 0.5) / rise
                for x in Int(bounds.minX)..<Int(bounds.maxX) {
                    let offset = (y * width + x) * 4
                    let u = (Double(x) - bounds.minX) / bounds.width
                    let p = u * density * 2 * .pi
                    let tongues = 0.57 + 0.24 * sin(p + seed + distance * 2) +
                        0.11 * sin(p * 1.87 - seed - distance * 5) + 0.08 * cos(p * 3.31 + seed + distance * 9)
                    let light = (Double(target[offset + 2]) * 0.2126 + Double(target[offset + 1]) * 0.7152
                                 + Double(target[offset]) * 0.0722) * Double(target[offset + 3]) / 65025
                    let limit = values[4] == 0 ? tongues : tongues * light
                    let heat = min(1, max(0, (limit - distance) * 2.4))
                    let alpha = Int((min(1, heat * 3) * opacity * 255).rounded())
                    if alpha > 0 {
                        let amber = UInt8((min(1, heat * heat * 1.2) * 255).rounded())
                        let white = UInt8((max(0, (heat - 0.7) / 0.3) * 255).rounded())
                        BGRA8.overwrite(SIMD4(white, amber, 255, 255), coverage: alpha, pixel: offset, in: target)
                    }
                }
            }
            return true
        }
        return completed ? output : nil
    })

    private static func selectionBounds(_ mask: Data?, width: Int, height: Int, cancelled: () -> Bool) -> CGRect? {
        guard let mask else { return CGRect(x: 0, y: 0, width: width, height: height) }
        var left = width, top = height, right = 0, bottom = 0
        for y in 0..<height {
            if cancelled() { return nil }
            for x in 0..<width where mask[y * width + x] != 0 {
                left = min(left, x)
                right = max(right, x + 1)
                top = min(top, y)
                bottom = max(bottom, y + 1)
            }
        }
        guard left < right, top < bottom else { return nil }
        return CGRect(x: left, y: height - bottom, width: right - left, height: bottom - top)
    }
}
