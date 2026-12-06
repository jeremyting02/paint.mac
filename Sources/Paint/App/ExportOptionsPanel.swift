import AppKit
import ImageIO

final class ExportOptionsPanel: NSPanel {
    private final class Renderer {
        private let snapshot: LayerStack
        private let format: RasterFormat
        private lazy var composite = snapshot.flattenedLayer()?.image

        init(snapshot: LayerStack, format: RasterFormat) {
            self.snapshot = snapshot
            self.format = format
        }

        func render(quality: Double, pngDepth: PaintFiles.PNGDepth?) throws -> (Data, CGImage?) {
            guard let composite else { throw CocoaError(.fileWriteUnknown) }
            let data = try PaintFiles.rasterData(composite, as: format, quality: quality, resolution: snapshot.resolution,
                                                pngDepth: pngDepth, metadata: snapshot.metadata)
            let source = CGImageSourceCreateWithData(data as CFData, nil)
            let thumbnail = source.flatMap {
                CGImageSourceCreateThumbnailAtIndex($0, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 960
                ] as CFDictionary)
            }
            return (data, thumbnail)
        }
    }

    private let renderer: Renderer
    private let queue = DispatchQueue(label: "paint.mac.export-preview", qos: .userInitiated)
    private var request: DispatchWorkItem?
    private var revision = 0
    private let preview = NSImageView()
    private let quality = NSSlider(value: 90, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let qualityValue = NSTextField(labelWithString: "90%")
    private let bitDepth = NSPopUpButton()
    private let status = NSTextField(labelWithString: "")
    private let export = NSButton(title: "Export", target: nil, action: nil)
    private(set) var encodedData: Data?

    init(snapshot: LayerStack, format: RasterFormat) {
        renderer = Renderer(snapshot: snapshot, format: format)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 490, height: format.isLossy || format == .png ? 400 : 366),
                   styleMask: [.titled], backing: .buffered, defer: false)
        title = "\(format.displayName) Save Options"
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.setAccessibilityLabel("Encoded export preview")
        preview.wantsLayer = true
        preview.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        let form = NSStackView(views: [preview])
        form.orientation = .vertical
        form.alignment = .leading
        form.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        form.spacing = 10
        preview.heightAnchor.constraint(equalToConstant: 300).isActive = true
        preview.widthAnchor.constraint(equalTo: form.widthAnchor, constant: -28).isActive = true

        if format.isLossy {
            quality.target = self
            quality.action = #selector(updatePreview)
            quality.isContinuous = true
            quality.setAccessibilityLabel("Export quality")
            quality.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
            qualityValue.alignment = .right
            qualityValue.widthAnchor.constraint(equalToConstant: 44).isActive = true
            form.addArrangedSubview(NSStackView(views: [NSTextField(labelWithString: "Quality"), quality, qualityValue]))
        } else if format == .png {
            bitDepth.addItems(withTitles: PaintFiles.PNGDepth.allCases.map(\.rawValue))
            bitDepth.target = self
            bitDepth.action = #selector(updatePreview)
            bitDepth.setAccessibilityLabel("PNG bit depth")
            form.addArrangedSubview(NSStackView(views: [NSTextField(labelWithString: "Bit Depth"), bitDepth]))
        }

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(closeSheet(_:)))
        cancel.keyEquivalent = "\u{1b}"
        export.target = self
        export.action = #selector(closeSheet(_:))
        export.keyEquivalent = "\r"
        export.isEnabled = false
        status.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [status, cancel, export])
        form.addArrangedSubview(buttons)
        buttons.widthAnchor.constraint(equalTo: form.widthAnchor, constant: -28).isActive = true
        contentView = form
    }

    @objc func updatePreview() {
        stopPreview()
        let requestedRevision = revision
        let selectedQuality = Int(quality.doubleValue.rounded())
        let selectedDepth = bitDepth.titleOfSelectedItem.flatMap(PaintFiles.PNGDepth.init(rawValue:))
        let renderer = self.renderer
        qualityValue.stringValue = "\(selectedQuality)%"
        encodedData = nil
        export.isEnabled = false
        status.stringValue = "Encoding…"
        status.toolTip = nil
        let task = DispatchWorkItem { [weak self] in
            let result = Result { try renderer.render(quality: Double(selectedQuality) / 100, pngDepth: selectedDepth) }
            DispatchQueue.main.async { [weak self] in
                guard let self, revision == requestedRevision else { return }
                switch result {
                case let .success((data, thumbnail)):
                    encodedData = data
                    preview.image = thumbnail.map { NSImage(cgImage: $0, size: .zero) }
                    let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
                    status.stringValue = thumbnail == nil ? "\(size) · Preview unavailable" : size
                    export.isEnabled = true
                case let .failure(error):
                    preview.image = nil
                    status.stringValue = "Encoding failed"
                    status.toolTip = error.localizedDescription
                }
            }
        }
        request = task
        queue.asyncAfter(deadline: .now() + .milliseconds(120), execute: task)
    }

    func stopPreview() {
        revision += 1
        request?.cancel()
        request = nil
    }

    @objc private func closeSheet(_ sender: NSButton) {
        guard sender !== export || encodedData != nil else { return }
        sheetParent?.endSheet(self, returnCode: sender === export ? .OK : .cancel)
    }
}
