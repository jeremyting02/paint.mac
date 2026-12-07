import Foundation
import Testing
@testable import Paint

struct PNGTextMetadataTests {
    // These complete PNG chunks contain synthetic tEXt and compressed iTXt.
    // The test fixtures include independently calculated CRCs.
    private let plain = Data(base64Encoded: "AAAAGHRFWHRBdXRob3IAcGFpbnQubWFjIGZpeHR1cmXGxh1Z")!
    private let international = Data(base64Encoded: """
        AAAAOWlUWHREZXNjcmlwdGlvbgABAGVuAAB4nHNUKK7MK8lILclMVsjMTUxPVXjUMEXhcXPb46adj5s7AMrfDo4rb3IW
        """)!

    @Test func pngTextSurvivesEditingAndPDNSave() throws {
        let pixels = Data([18, 42, 78, 255])
        let image = try #require(BGRA8.image(from: pixels, width: 1, height: 1))
        var original = try PaintFiles.pngData(image)
        original.insert(contentsOf: plain + international, at: original.endIndex - 12)
        let document = PaintDocument()
        try document.read(from: original, ofType: "PNG Image")
        let stack = try #require(document.stack)
        let importedText = stack.metadata.filter { $0.key.hasPrefix("paint.mac:png-text:") }
        #expect(importedText.count == 2)
        let reopened = try PDNFile.read(document.data(ofType: "Paint.NET Project"))
        let exported = try PaintFiles.rasterData(reopened, as: .png)
        #expect(exported.range(of: plain) != nil)
        #expect(exported.range(of: international) != nil)
        let raster = try PaintFiles.decodeRaster(exported, expected: .png)
        #expect(BGRA8.pixels(from: raster.image) == pixels)
    }

    @Test func malformedTextAndUnrelatedPDNMetadataAreSkipped() throws {
        let image = try #require(BGRA8.image(from: Data([0, 0, 0, 255]), width: 1, height: 1))
        let png = try PaintFiles.pngData(image)
        var input = png
        var badCRC = international
        badCRC[badCRC.index(before: badCRC.endIndex)] ^= 1
        input.insert(contentsOf: plain + badCRC, at: input.endIndex - 12)
        #expect(PNGTextMetadata.read(from: input).count == 1)
        let forgedChunk = PDNMetadata(key: "paint.mac:png-text:0", value: Data("IDATdata".utf8).base64EncodedString())
        let oversized = PDNMetadata(key: "paint.mac:png-text:1", value: String(repeating: "a", count: 800_000))
        #expect(PNGTextMetadata.appending([forgedChunk, oversized], to: png) == png)
    }
}
