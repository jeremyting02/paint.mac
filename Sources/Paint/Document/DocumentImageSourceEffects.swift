import AppKit

extension PaintDocument {
    @objc func applyImageSourceEffect(_ sender: NSMenuItem) {
        guard canFilterActiveLayer, let effect = ImageSourceEffect(rawValue: sender.tag), let stack else { return }
        switch effect {
        case .applyAlphaMask:
            let layers = stack.layers.enumerated().reversed().compactMap { index, layer in
                index == stack.active ? nil : ImageSourceEffect.Source(image: layer.image, name: layer.name)
            }
            if let filter = effect.filter(sources: layers) {
                showFilter(filter) { values in ImageSourceEffect.repeatMask(layers[Int(values[0])], values: values) }
            }
        case .fillClipboard, .pasteAlpha:
            guard let image = Self.image(on: .general) else { NSSound.beep(); return }
            if let filter = effect.filter(sources: [.init(image: image, name: "Clipboard")]) { showFilter(filter) }
        case .fillFile:
            guard let window = windowForSheet else { return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = RasterFormat.readable.map(\.contentType)
            panel.beginSheetModal(for: window) { [weak self] response in
                guard response == .OK, let url = panel.url else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    do {
                        let image = try PaintFiles.readRaster(Data(contentsOf: url, options: .mappedIfSafe))
                        if let filter = effect.filter(sources: [.init(image: image, name: url.lastPathComponent)]) {
                            showFilter(filter)
                        }
                    } catch {
                        presentError(error)
                    }
                }
            }
        }
    }
}
