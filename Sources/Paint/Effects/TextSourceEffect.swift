import CoreGraphics
import Foundation

enum TextSourceEffect: Int, CaseIterable {
    case meme, text, dimensions, chart

    var title: String {
        switch self {
        case .meme: "Meme Maker"
        case .text: "Text Fun Factory"
        case .dimensions: "Dimensions"
        case .chart: "Chart / Graph"
        }
    }

    var category: String {
        switch self {
        case .meme: "Photo"
        case .text: "Text Formations"
        case .dimensions, .chart: "Render"
        }
    }

    var prompts: [String] {
        switch self {
        case .meme: ["Top Caption", "Bottom Caption", "Font"]
        case .text: ["Text", "Font"]
        case .dimensions: ["Label"]
        case .chart: ["Chart Title", "Values (comma-separated)"]
        }
    }

    var defaults: [String] {
        switch self {
        case .meme: ["", "", "Impact"]
        case .text: ["", "Helvetica-Bold"]
        case .dimensions: [""]
        case .chart: ["", "8, 13, 5, 10"]
        }
    }

    func filter(fields: [String]) -> RasterFilter? {
        guard fields.count == prompts.count, fields.allSatisfy({ $0.utf8.count <= 4096 }) else { return nil }
        switch self {
        case .meme:
            guard !fields[0].isEmpty || !fields[1].isEmpty else { return nil }
            return captions(top: fields[0], bottom: fields[1], font: fields[2])
        case .text:
            let lines = fields[0].split(whereSeparator: \.isNewline).map(String.init)
            guard !lines.isEmpty, lines.count <= 48 else { return nil }
            return styledText(lines, font: fields[1])
        case .dimensions:
            return dimensions(label: fields[0])
        case .chart:
            let fieldsForValues = fields[1].split(separator: ",", omittingEmptySubsequences: false)
            let numbers = fieldsForValues.compactMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            guard numbers.count == fieldsForValues.count, (1...64).contains(numbers.count),
                  numbers.allSatisfy({ $0.isFinite && abs($0) <= 1e12 }) else { return nil }
            return chart(title: fields[0], numbers: numbers)
        }
    }

    private func captions(top: String, bottom: String, font: String) -> RasterFilter {
        .renderOverlay(title, category: category, [
            .init("Top Size", 2...30, 12), .init("Bottom Size", 2...30, 12),
            .init("Inset", 0...25, 3), .init("Outline Width", 0...30, 2),
            .init("Text Color", color: 0xffffffff), .init("Outline Color", color: 0xff000000)
        ]) { context, bounds, values in
            let fill = RasterFilter.effectColor(values[4]), outline = RasterFilter.effectColor(values[5])
            let inset = min(bounds.width, bounds.height) * values[2] / 100
            let width = bounds.width - 2 * inset
            let topSize = bounds.height * values[0] / 100, bottomSize = bounds.height * values[1] / 100
            RasterFilter.drawLabel(top, in: context,
                                   center: CGPoint(x: bounds.midX, y: bounds.maxY - inset - topSize / 2),
                                   size: topSize, width: width, fill: fill, outline: outline, outlineWidth: values[3],
                                   font: font)
            RasterFilter.drawLabel(bottom, in: context,
                                   center: CGPoint(x: bounds.midX, y: bounds.minY + inset + bottomSize / 2),
                                   size: bottomSize, width: width, fill: fill, outline: outline, outlineWidth: values[3],
                                   font: font)
        }
    }

    private func styledText(_ lines: [String], font: String) -> RasterFilter {
        .renderOverlay(title, category: category, [
            .init("Text Size", 2...70, 24), .init("Center X", 0...100, 50), .init("Center Y", 0...100, 50),
            .init("Fill", color: 0xffeeeeee), .init("Gradient End", color: 0xff4488cc),
            .init("Fill Style", choices: ["Solid", "Gradient"]),
            .init("Outline", color: 0xff202020), .init("Outline Width", 0...40, 2),
            .init("Shadow", choices: ["Off", "On"])
        ]) { context, bounds, values in
            let x = bounds.minX + bounds.width * values[1] / 100
            let y = bounds.maxY - bounds.height * values[2] / 100
            let size = min(bounds.height * values[0] / 100, bounds.height / Double(lines.count))
            let width = bounds.width * 0.95
            let start = y + Double(lines.count - 1) * size * 0.6
            let fill = RasterFilter.effectColor(values[3])
            let gradient = values[5] == 0 ? nil : RasterFilter.effectColor(values[4])
            let outline = RasterFilter.effectColor(values[6])
            for (index, text) in lines.enumerated() {
                let center = CGPoint(x: x, y: start - Double(index) * size * 1.2)
                if values[8] == 1 {
                    let offset = CGPoint(x: center.x + size * 0.06, y: center.y - size * 0.06)
                    RasterFilter.drawLabel(text, in: context, center: offset, size: size, width: width,
                                           fill: RasterFilter.effectColor(Double(0x88000000)), font: font)
                }
                RasterFilter.drawLabel(text, in: context, center: center, size: size, width: width, fill: fill,
                                       outline: outline, outlineWidth: values[7], font: font, gradientEnd: gradient)
            }
        }
    }

    private func dimensions(label: String) -> RasterFilter {
        .renderOverlay(title, category: category, [
            .init("Length", 5...100, 80), .init("Angle", -180...180, 0), .init("Line Width", 1...40, 2),
            .init("Arrow Size", 1...50, 8), .init("Text Size", 1...150, 16), .init("Color", color: 0xff000000)
        ]) { context, bounds, values in
            let angle = values[1] * .pi / 180
            let dx = cos(angle), dy = sin(angle)
            let maximum = min(bounds.width / max(0.001, abs(dx)), bounds.height / max(0.001, abs(dy)))
            let radius = maximum * values[0] / 200
            let arrow = min(radius, values[3])
            let color = RasterFilter.effectColor(values[5])
            context.translateBy(x: bounds.midX, y: bounds.midY)
            context.rotate(by: angle)
            context.setStrokeColor(color)
            context.setLineWidth(values[2])
            context.setLineJoin(.round)
            context.move(to: CGPoint(x: -radius, y: 0))
            context.addLine(to: CGPoint(x: radius, y: 0))
            for direction in [-1.0, 1.0] {
                let tip = direction * radius
                let base = tip - direction * arrow
                context.move(to: CGPoint(x: base, y: -arrow / 2))
                context.addLine(to: CGPoint(x: tip, y: 0))
                context.addLine(to: CGPoint(x: base, y: arrow / 2))
            }
            context.strokePath()
            RasterFilter.drawLabel(label, in: context, center: CGPoint(x: 0, y: values[4] / 2 + values[2] * 2),
                                   size: values[4], width: radius * 2, fill: color)
        }
    }

    private func chart(title chartTitle: String, numbers: [Double]) -> RasterFilter {
        .renderOverlay(title, category: category, [
            .init("Style", choices: ["Bar", "Line", "Pie"]),
            .init("Accent", color: 0xff287ac3), .init("Background", color: 0xfffafafa),
            .init("Text", color: 0xff222222)
        ]) { context, bounds, values in
            let accent = RasterFilter.effectColor(values[1]), text = RasterFilter.effectColor(values[3])
            context.setFillColor(RasterFilter.effectColor(values[2]))
            context.fill(bounds)
            let plot = bounds.insetBy(dx: bounds.width * 0.09, dy: bounds.height * 0.15)
            RasterFilter.drawLabel(chartTitle, in: context,
                                   center: CGPoint(x: bounds.midX, y: bounds.maxY - bounds.height * 0.075),
                                   size: bounds.height * 0.08, width: plot.width, fill: text)
            if values[0] == 2 {
                let sum = numbers.reduce(0) { $0 + max(0, $1) }
                guard sum > 0 else { return }
                let center = CGPoint(x: plot.midX, y: plot.midY)
                let radius = min(plot.width, plot.height) / 2
                var start = CGFloat.pi / 2
                for (index, number) in numbers.enumerated() where number > 0 {
                    let end = start + number / sum * .pi * 2
                    let shade = WorkspaceColor.hsvComponents(hue: (Double(index) * 0.618).truncatingRemainder(dividingBy: 1),
                                                               saturation: 0.65, value: 0.84)
                    context.setFillColor(CGColor(srgbRed: shade.red, green: shade.green, blue: shade.blue, alpha: 1))
                    context.move(to: center)
                    context.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
                    context.closePath()
                    context.fillPath()
                    start = end
                }
            } else {
                let low = min(0, numbers.min() ?? 0), high = max(0, numbers.max() ?? 0)
                let range = high == low ? 1 : high - low
                let baseline = plot.minY - low / range * plot.height
                let cell = plot.width / Double(numbers.count)
                context.setStrokeColor(text)
                context.move(to: CGPoint(x: plot.minX, y: baseline))
                context.addLine(to: CGPoint(x: plot.maxX, y: baseline))
                context.strokePath()
                context.setFillColor(accent)
                context.setStrokeColor(accent)
                context.setLineWidth(max(1, bounds.width / 200))
                for (index, number) in numbers.enumerated() {
                    let x = plot.minX + (Double(index) + 0.5) * cell
                    let y = baseline + number / range * plot.height
                    if values[0] == 0 {
                        context.fill(CGRect(x: x - cell * 0.35, y: min(y, baseline),
                                            width: cell * 0.7, height: abs(y - baseline)))
                    } else if index == 0 {
                        context.move(to: CGPoint(x: x, y: y))
                    } else {
                        context.addLine(to: CGPoint(x: x, y: y))
                    }
                }
                context.strokePath()
            }
        }
    }
}
