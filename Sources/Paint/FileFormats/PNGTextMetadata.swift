import CZlib
import Foundation

enum PNGTextMetadata {
    private static let signature = Data([137, 80, 78, 71, 13, 10, 26, 10])
    private static let keyPrefix = "paint.mac:png-text:"
    private static let byteLimit = 512 * 1024
    private static let countLimit = 256

    static func read(from png: Data) -> [PDNMetadata] {
        guard png.starts(with: signature) else { return [] }
        var metadata: [PDNMetadata] = []
        var remainingTextBytes = byteLimit
        var textChunksSeen = 0
        var offset = png.startIndex + signature.count
        while png.endIndex - offset >= 12, textChunksSeen < countLimit {
            let length = Int(png[offset..<(offset + 4)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
            guard length <= png.endIndex - offset - 12 else { break }
            let contentStart = offset + 4
            let contentEnd = offset + 8 + length
            let type = String(bytes: png[contentStart..<(contentStart + 4)], encoding: .ascii)
            if type == "IEND" { break }
            // Include compressed as well as decoded sizes in the metadata budget.
            if type == "tEXt" || type == "iTXt" {
                textChunksSeen += 1
                guard length + 4 <= remainingTextBytes else {
                    offset = contentEnd + 4
                    continue
                }
                let contents = Data(png[contentStart..<contentEnd])
                let storedCRC = png[contentEnd..<(contentEnd + 4)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
                if storedCRC == checksum(contents), let cost = costOfTextChunk(contents, budget: remainingTextBytes) {
                    metadata.append(PDNMetadata(key: keyPrefix + String(metadata.count), value: contents.base64EncodedString()))
                    remainingTextBytes -= cost
                }
            }
            offset = contentEnd + 4
        }
        return metadata
    }

    static func appending(_ metadata: [PDNMetadata], to png: Data) -> Data {
        guard png.starts(with: signature), png.count >= 20,
              png.suffix(12).prefix(8).elementsEqual([0, 0, 0, 0, 73, 69, 78, 68]) else { return png }
        var chunks = Data()
        var remainingTextBytes = byteLimit
        var count = 0
        for entry in metadata where entry.key.hasPrefix(keyPrefix) {
            guard count < countLimit else { break }
            count += 1
            guard entry.value.utf8.count <= (remainingTextBytes + 2) / 3 * 4,
                  let contents = Data(base64Encoded: entry.value),
                  let cost = costOfTextChunk(contents, budget: remainingTextBytes) else { continue }
            chunks.append(bigEndianBytes(UInt32(contents.count - 4)))
            chunks.append(contents)
            chunks.append(bigEndianBytes(checksum(contents)))
            remainingTextBytes -= cost
        }
        guard !chunks.isEmpty else { return png }
        var result = png
        result.insert(contentsOf: chunks, at: result.endIndex - 12)
        return result
    }

    private static func costOfTextChunk(_ contents: Data, budget: Int) -> Int? {
        guard contents.count >= 6, contents.count <= budget,
              let separator = contents.dropFirst(4).prefix(80).firstIndex(of: 0),
              separator > 4 else { return nil }
        switch String(bytes: contents.prefix(4), encoding: .ascii) {
        case "tEXt": return contents.count
        case "iTXt":
            let flag = separator + 1
            guard contents.count > flag + 1, contents[flag] <= 1, contents[flag + 1] == 0,
                  let languageEnd = contents[(flag + 2)...].firstIndex(of: 0),
                  let translationEnd = contents[(languageEnd + 1)...].firstIndex(of: 0) else { return nil }
            if contents[flag] == 0 { return contents.count }
            let compressed = contents[(translationEnd + 1)...]
            guard !compressed.isEmpty, budget > contents.count else { return nil }
            var buffer = Data(count: budget - contents.count)
            var decodedSize = uLongf(buffer.count)
            let status = buffer.withUnsafeMutableBytes { (decoded: UnsafeMutableRawBufferPointer) in
                compressed.withUnsafeBytes { (encoded: UnsafeRawBufferPointer) in
                    uncompress(decoded.bindMemory(to: UInt8.self).baseAddress, &decodedSize,
                               encoded.bindMemory(to: UInt8.self).baseAddress, uLong(encoded.count))
                }
            }
            return status == Z_OK ? contents.count + Int(decodedSize) : nil
        default: return nil
        }
    }

    private static func checksum(_ contents: Data) -> UInt32 {
        contents.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            UInt32(crc32(0, bytes.bindMemory(to: UInt8.self).baseAddress, uInt(bytes.count)))
        }
    }

    private static func bigEndianBytes(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }
}
