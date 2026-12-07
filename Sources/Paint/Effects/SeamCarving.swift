import Foundation

enum SeamCarving {
    static let filter = RasterFilter("Seam Carving", category: "Photo", [
        .init("Reduce", choices: ["Width", "Height"]), .init("Seams", 1...200, 1)
    ], renderSelected: { source, width, height, mask, values, cancelled in
        guard mask == nil else { return source }
        return carve(source, width: width, height: height, horizontalSeam: values[0] == 1,
                     count: Int(values[1]), cancelled: cancelled)
    })

    private static func carve(_ source: Data, width: Int, height: Int, horizontalSeam: Bool,
                              count: Int, cancelled: () -> Bool) -> Data? {
        let columns = horizontalSeam ? height : width
        let rows = horizontalSeam ? width : height
        guard columns > 1 else { return source }
        var pixels = [UInt32](repeating: 0, count: columns * rows)
        source.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for row in 0..<rows {
                for column in 0..<columns {
                    let offset = horizontalSeam ? column * width + row : row * width + column
                    pixels[row * columns + column] = bytes.loadUnaligned(fromByteOffset: offset * 4, as: UInt32.self)
                }
            }
        }

        let unreachable = Int.max / 4
        var active = columns
        var previous = [Int](repeating: 0, count: columns)
        var next = previous
        var directions = [Int8](repeating: 0, count: columns * rows)
        for _ in 0..<min(count, columns - 1) {
            for row in 0..<rows {
                if cancelled() { return nil }
                let start = row * columns
                let above = max(0, row - 1) * columns
                let below = min(rows - 1, row + 1) * columns
                for column in 0..<active {
                    let index = start + column
                    guard pixels[index] >> 24 == 255 else { next[column] = unreachable; continue }
                    let left = start + max(0, column - 1), right = start + min(active - 1, column + 1)
                    let energy = colorDifference(pixels[left], pixels[right])
                        + colorDifference(pixels[above + column], pixels[below + column])
                    if row == 0 {
                        next[column] = energy
                        continue
                    }
                    var closest = column
                    if column > 0, previous[column - 1] < previous[closest] { closest = column - 1 }
                    if column + 1 < active, previous[column + 1] < previous[closest] { closest = column + 1 }
                    directions[index] = Int8(closest - column)
                    next[column] = min(unreachable, previous[closest] + energy)
                }
                swap(&previous, &next)
            }
            // Start at the lowest-energy endpoint. Stable tie-breaking makes repeat deterministic.
            guard var column = (0..<active).min(by: { previous[$0] < previous[$1] }),
                  previous[column] != unreachable else { break }
            for row in (0..<rows).reversed() {
                if cancelled() { return nil }
                let start = row * columns
                let incoming = Int(directions[start + column])
                for resolved in column..<(active - 1) { pixels[start + resolved] = pixels[start + resolved + 1] }
                pixels[start + active - 1] = 0
                column += incoming
            }
            active -= 1
        }
        guard active < columns else { return source }
        var output = Data(count: source.count)
        let complete = output.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            for row in 0..<rows {
                if cancelled() { return false }
                for column in 0..<columns {
                    let offset = horizontalSeam ? column * width + row : row * width + column
                    bytes.storeBytes(of: pixels[row * columns + column], toByteOffset: offset * 4, as: UInt32.self)
                }
            }
            return true
        }
        return complete ? output : nil
    }

    private static func colorDifference(_ a: UInt32, _ b: UInt32) -> Int {
        abs(Int(a & 255) - Int(b & 255)) + abs(Int((a >> 8) & 255) - Int((b >> 8) & 255))
            + abs(Int((a >> 16) & 255) - Int((b >> 16) & 255))
    }
}
