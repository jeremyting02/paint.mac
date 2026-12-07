import AppKit
import UniformTypeIdentifiers

@objc(PaintDocument)
final class PaintDocument: NSDocument {
    enum LayerCommand: Int, CaseIterable {
        case add, delete, duplicate, mergeDown, importFromFile
        case selectTop, selectAbove, selectBelow, selectBottom, toggleVisibility
        case moveToTop, moveUp, moveDown, moveToBottom, properties

        var title: String {
            ["Add Layer", "Delete Layer", "Duplicate Layer", "Merge Layer Down", "Import From File…",
             "Select Top Layer", "Select Layer Above", "Select Layer Below", "Select Bottom Layer", "Show Layer",
             "Move Layer to Top", "Move Layer Up", "Move Layer Down", "Move Layer to Bottom", "Layer Properties…"][rawValue]
        }
    }

    private static let projectType = "Paint.NET Project"
    private static let projectContentType = UTType(importedAs: "com.paintdotnet.pdn")
    private static let pixelClipboardTypes: [NSPasteboard.PasteboardType] = [.png, .tiff, .init(UTType.jpeg.identifier)]
    private static let pixelOriginType = NSPasteboard.PasteboardType("local.paintmac.pixel-origin")

    private struct PixelOrigin: Codable {
        let x: Int
        let y: Int

        static func read(from data: Data?, for image: CGImage) -> CGPoint? {
            guard let data, data.count <= 64, let origin = try? JSONDecoder().decode(Self.self, from: data),
                  (0...(Int.max - image.width)).contains(origin.x),
                  (0...(Int.max - image.height)).contains(origin.y),
                  LayerStack.supportsCanvas(width: origin.x + image.width, height: origin.y + image.height)
            else { return nil }
            return CGPoint(x: origin.x, y: origin.y)
        }
    }
    private(set) var stack: LayerStack? { didSet { stackRevision &+= 1 } }
    private(set) var stackRevision = 0
    private var activeJob: DocumentJob?
    var hasBackgroundJob: Bool { activeJob != nil }
    var image: CGImage? { stack?.activeLayer.image }
    private(set) var editor: EditorView?
    private(set) var historyEntries = ["New Image"]
    private(set) var historyPosition = 0

    override var isDocumentEdited: Bool {
        editor?.canvas.hasPendingPixelEdit == true || super.isDocumentEdited
    }

    override func updateChangeCount(_ change: NSDocument.ChangeType) {
        // Selection and preview steps are undoable, but leave the saved layer data alone.
        guard change.rawValue & NSDocument.ChangeType.changeDiscardable.rawValue == 0 else { return }
        super.updateChangeCount(change)
    }

    func selectLayer(_ index: Int) {
        guard let stack, stack.layers.indices.contains(index), index != stack.active else { return }
        editor?.canvas.finishSelection()
        self.stack?.active = index
        editor?.refreshImage()
    }

    @objc func cropSelection(_ sender: Any?) {
        guard let canvas = editor?.canvas, let rect = canvas.cropRect, let outline = canvas.selectionOutline else { return }
        canvas.finishLiveEdit()
        guard var next = stack else { return }
        let mask = outline.pixelRectangle ? nil : outline.mask(in: rect, imageHeight: next.activeLayer.image.height)
        guard outline.pixelRectangle || mask != nil else { return }
        for index in next.layers.indices {
            guard next.layers[index].crop(to: rect, keeping: mask) else { return }
        }
        applyEdit(replacingStack: next, actionName: "Crop to Selection", selectionChange: (outline, nil))
    }

    @objc func copySelection(_ sender: Any?) {
        guard let image, let text = editor?.canvas.copyableOutline?.clipboardText(imageHeight: image.height) else { return }
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        clipboard.setString(text, forType: .string)
    }

    var editingTextView: NSTextView? {
        if let input = editor?.window?.firstResponder as? NSTextView, input.isFieldEditor { return input }
        return editor?.canvas.focusedTextInput
    }

    @objc func cut(_ sender: Any?) {
        if let input = editingTextView { input.cut(sender) }
        else { copyPixels(to: .general, cutting: true) }
    }

    @objc func copy(_ sender: Any?) {
        if let input = editingTextView { input.copy(sender) }
        else { copyPixels(to: .general, cutting: false) }
    }
    @objc func copyFlattened(_ sender: Any?) { copyPixels(to: .general, cutting: false, flattened: true) }
    @objc func paste(_ sender: Any?) {
        if let input = editingTextView { input.pasteAsPlainText(sender) }
        else { pastePixels(from: .general) }
    }
    @objc func pasteIntoNewLayer(_ sender: Any?) { pastePixels(from: .general, intoNewLayer: true) }
    @objc func pasteIntoNewImage(_ sender: Any?) { pasteNewImage(from: .general) }

    func copyPixels(to clipboard: NSPasteboard, cutting: Bool, flattened: Bool = false) {
        guard let canvas = editor?.canvas, canvas.canCopyPixels, let layer = canvas.copyableLayer,
              var copied = flattened ? stack?.copyingFlattened(preview: layer) : layer else { return }
        var cutLayer: PaintLayer?
        var origin = PixelOrigin(x: 0, y: 0)
        if let outline = canvas.copyableOutline {
            let bounds = outline.bounds.integral
            let height = layer.image.height
            let region = CGRect(x: bounds.minX, y: CGFloat(height) - bounds.maxY,
                                width: bounds.width, height: bounds.height)
            let mask = outline.pixelRectangle ? nil : outline.mask(in: region, imageHeight: height)
            guard outline.pixelRectangle || mask != nil, copied.crop(to: region, keeping: mask) else { return }
            origin = PixelOrigin(x: Int(region.minX), y: Int(region.minY))
            if cutting {
                guard let source = layer.straightPixels,
                      let cleared = layer.withPixels(layer.clearing(region, mask: mask, from: source)) else { return }
                cutLayer = cleared
            }
        } else if cutting {
            return
        }

        guard let data = try? PaintFiles.pngData(copied.image),
              let originData = try? JSONEncoder().encode(origin) else { return }
        let item = NSPasteboardItem()
        guard item.setData(data, forType: .png), item.setData(originData, forType: Self.pixelOriginType) else { return }
        clipboard.clearContents()
        guard clipboard.writeObjects([item]) else { return }
        if let cutLayer {
            canvas.finishLiveEdit()
            canvas.completeMoveDrag()
            commitSelectedPixelsTransform(cutLayer, to: nil, actionName: "Cut")
        }
    }

    static func image(on clipboard: NSPasteboard) -> CGImage? {
        clipboardPixels(from: clipboard)?.image
    }

    private static func clipboardPixels(from clipboard: NSPasteboard) -> (image: CGImage, origin: CGPoint?)? {
        guard let items = clipboard.pasteboardItems else { return nil }
        for type in Self.pixelClipboardTypes {
            if let item = items.first(where: { $0.types.contains(type) }),
               let data = item.data(forType: type), let image = PaintFiles.readClipboardImage(data) {
                let origin = type == .png ? PixelOrigin.read(from: item.data(forType: pixelOriginType), for: image) : nil
                return (image, origin)
            }
        }
        return nil
    }

    func pastePixels(from clipboard: NSPasteboard, intoNewLayer: Bool = false) {
        guard let stack, editor != nil,
              intoNewLayer ? stack.canDuplicate : stack.activeLayer.isVisible else { return }
        guard let (pasted, origin) = Self.clipboardPixels(from: clipboard) else { NSSound.beep(); return }
        let requiredWidth = max(pasted.width, stack.activeLayer.image.width)
        let requiredHeight = max(pasted.height, stack.activeLayer.image.height)
        if requiredWidth == stack.activeLayer.image.width && requiredHeight == stack.activeLayer.image.height {
            performPaste(pasted, origin: origin, intoNewLayer: intoNewLayer, expand: false)
        } else if let window = windowForSheet, window.attachedSheet == nil {
            let alert = NSAlert()
            alert.messageText = "The clipboard image is larger than the canvas."
            let requiredLayers = stack.layers.count + (intoNewLayer ? 1 : 0)
            let canExpand = requiredLayers <= LayerStack.layerCapacity(width: requiredWidth, height: requiredHeight)
            if canExpand { alert.addButton(withTitle: "Expand Canvas") }
            alert.addButton(withTitle: "Keep Canvas Size")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: window) { [weak self] response in
                if canExpand && response == .alertFirstButtonReturn {
                    self?.performPaste(pasted, origin: origin, intoNewLayer: intoNewLayer, expand: true)
                } else if response == (canExpand ? .alertSecondButtonReturn : .alertFirstButtonReturn) {
                    self?.performPaste(pasted, origin: origin, intoNewLayer: intoNewLayer, expand: false)
                }
            }
        }
    }

    func performPaste(_ pasted: CGImage, origin: CGPoint? = nil, intoNewLayer: Bool, expand: Bool) {
        guard let canvas = editor?.canvas else { return }
        if !intoNewLayer && !expand {
            canvas.pastePixels(pasted, sourceOrigin: origin)
            return
        }
        canvas.finishSelection()
        guard var prepared = stack else { return }
        do {
            if expand {
                prepared = try prepared.resizedCanvas(width: max(prepared.activeLayer.image.width, pasted.width),
                                                       height: max(prepared.activeLayer.image.height, pasted.height),
                                                       anchor: .topLeft)
            }
            if intoNewLayer { try prepared.insertBlankLayer() }
            canvas.pastePixels(pasted, sourceOrigin: origin, replacingStack: prepared, fromTopLeft: expand,
                               actionName: intoNewLayer ? "Paste into New Layer" : "Paste")
        } catch {
            presentError(error)
        }
    }

    func pasteNewImage(from clipboard: NSPasteboard) {
        guard let pasted = Self.image(on: clipboard), let document = Self.makePastedImage(from: pasted) else {
            NSSound.beep()
            return
        }
        document.showWindows()
    }

    static func makePastedImage(from pasted: CGImage) -> PaintDocument? {
        let profile = RGBColorProfile.usefulProfile(for: pasted.colorSpace)
        guard let blank = LayerStack.blank(width: pasted.width, height: pasted.height, colorProfile: profile)
        else { return nil }
        let document = PaintDocument()
        document.fileType = Self.projectType
        document.stack = blank
        NSDocumentController.shared.addDocument(document)
        document.makeWindowControllers()
        document.editor?.canvas.pastePixels(pasted, fromTopLeft: true, actionName: "Paste into New Image")
        return document
    }

    @objc func pasteSelection(_ sender: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        let tag = (sender as? NSMenuItem)?.tag ?? 0
        guard SelectionOutline.Mode.allCases.indices.contains(tag) else { return }
        pasteSelection(text, mode: SelectionOutline.Mode.allCases[tag])
    }

    func pasteSelection(_ text: String, mode: SelectionOutline.Mode) {
        guard let canvas = editor?.canvas, let outline = clipboardOutline(from: text) else { return }
        canvas.finishSelection()
        let combined = mode.applying(outline, to: canvas.selectionOutline)
        let name = mode == .replace ? "Paste Selection" : "Paste Selection (\(mode.rawValue))"
        commitSelection(combined, actionName: name)
    }

    private func clipboardOutline(from text: String) -> SelectionOutline? {
        guard let image else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        return SelectionOutline(clipboardText: text, imageHeight: image.height)?.clipped(to: bounds)
    }

    @objc func deselect(_ sender: Any?) {
        guard let canvas = editor?.canvas else { return }
        canvas.finishSelection()
        canvas.cancelEditingGesture()
        commitSelection(nil, actionName: "Deselect")
    }

    func addLayer() {
        editor?.canvas.finishSelection()
        guard var next = stack, (try? next.insertBlankLayer()) != nil else { return }
        applyEdit(replacingStack: next, actionName: "Add Layer")
    }

    func setLayerVisibility(_ visible: Bool, at index: Int) {
        editor?.canvas.finishSelection()
        guard var next = stack, next.layers.indices.contains(index),
              next.layers[index].isVisible != visible else { return }
        next.layers[index].isVisible = visible
        applyEdit(replacingStack: next, actionName: visible ? "Show Layer" : "Hide Layer")
    }

    func moveLayer(by offset: Int) {
        guard let active = stack?.active else { return }
        reorderLayer(at: active, to: active + offset)
    }

    func reorderLayer(at source: Int, to destination: Int) {
        editor?.canvas.finishSelection()
        guard var next = stack, source != destination, next.layers.indices.contains(source),
              next.layers.indices.contains(destination) else { return }
        let moved = next.layers.remove(at: source)
        next.layers.insert(moved, at: destination)
        if next.active == source {
            next.active = destination
        } else if source < next.active && next.active <= destination {
            next.active -= 1
        } else if destination <= next.active && next.active < source {
            next.active += 1
        }
        applyEdit(replacingStack: next, actionName: "Move Layer")
    }

    func deleteLayer() {
        editor?.canvas.finishSelection()
        guard var next = stack, next.layers.count > 1 else { return }
        next.layers.remove(at: next.active)
        next.active = min(next.active, next.layers.count - 1)
        applyEdit(replacingStack: next, actionName: "Delete Layer")
    }

    func duplicateLayer() {
        editor?.canvas.finishSelection()
        guard var next = stack, next.duplicateActiveLayer() else { return }
        applyEdit(replacingStack: next, actionName: LayerCommand.duplicate.title)
    }

    func mergeLayerDown() {
        editor?.canvas.finishSelection()
        guard var next = stack, next.mergeActiveLayerDown() else { return }
        applyEdit(replacingStack: next, actionName: LayerCommand.mergeDown.title)
    }

    private func showImportPanel() {
        editor?.canvas.finishSelection()
        guard let window = windowForSheet, window.attachedSheet == nil, stack?.canDuplicate == true else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = RasterFormat.readable.map(\.contentType) + [Self.projectContentType]
        panel.allowsMultipleSelection = true
        panel.directoryURL = fileURL?.deletingLastPathComponent()
        panel.prompt = "Import"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self else { return }
            do {
                try self.importLayerFiles(panel.urls)
            } catch {
                self.presentError(error)
            }
        }
    }

    func importLayerFiles(_ urls: [URL]) throws {
        editor?.canvas.finishSelection()
        guard var next = stack, !urls.isEmpty else { return }
        let capacity = next.remainingLayerCapacity
        guard urls.count <= capacity else { throw PDNError.tooLarge }
        var incoming: [PaintLayer] = []
        var width = next.activeLayer.image.width
        var height = next.activeLayer.image.height
        for url in urls {
            guard incoming.count < capacity else { throw PDNError.tooLarge }
            let imported = try PaintFiles.layersForImport(from: url)
            for layer in imported {
                width = max(width, layer.image.width)
                height = max(height, layer.image.height)
            }
            let totalLayers = next.layers.count + incoming.count + imported.count
            guard totalLayers <= LayerStack.layerCapacity(width: width, height: height) else { throw PDNError.tooLarge }
            incoming += imported
        }
        try next.importLayers(incoming)
        applyEdit(replacingStack: next, actionName: "Import From File")
    }

    @objc func flattenLayers(_ sender: Any?) {
        editor?.canvas.finishSelection()
        guard var next = stack, next.layers.count > 1 else { return }
        guard let flat = next.flattenedLayer() else {
            presentError(CocoaError(.fileWriteUnknown))
            return
        }
        next.layers = [flat]
        next.active = 0
        applyEdit(replacingStack: next, actionName: "Flatten")
    }

    func showLayerProperties() {
        editor?.canvas.finishSelection()
        guard let original = stack, let window = windowForSheet, window.attachedSheet == nil,
              let canvas = editor?.canvas else { return }
        let panel = LayerPropertiesPanel(layer: original.activeLayer)
        panel.preview = { [weak canvas] layer in
            var preview = original
            preview.layers[original.active] = layer
            canvas?.layerPreview = preview
        }
        window.beginSheet(panel) { [weak self, weak canvas] response in
            canvas?.layerPreview = nil
            guard response == .OK, let self, var next = self.stack,
                  next.layers.indices.contains(original.active),
                  next.layers[original.active].image === original.activeLayer.image else { return }
            let edited = panel.editedLayer, before = original.activeLayer
            guard edited.name != before.name || edited.isVisible != before.isVisible ||
                  edited.opacity != before.opacity || edited.blendMode != before.blendMode else { return }
            next.layers[original.active] = edited
            self.applyEdit(replacingStack: next, actionName: "Layer Properties")
        }
    }

    func commitSelection(_ outline: SelectionOutline?, actionName: String) {
        guard let canvas = editor?.canvas, canvas.selectionOutline != outline else { return }
        applyEdit(actionName: actionName, selectionChange: (canvas.selectionOutline, outline))
    }

    func commitPaintLayer(_ layer: PaintLayer, actionName: String) {
        guard var next = stack else { return }
        next.layers[next.active] = layer
        applyEdit(replacingStack: next, actionName: actionName)
    }

    func commitRasterDrawing(_ drawing: RasterDrawing, layer: PaintLayer) {
        guard var next = stack else { return }
        let patch = drawing.undoPatch(layerIndex: next.active)
        next.layers[next.active] = layer
        applyEdit(replacingStack: next, actionName: drawing.title, rasterUndo: patch)
    }

    func recordMove(from before: CanvasView.MoveSession?, to after: CanvasView.MoveSession, actionName: String) {
        applyEdit(actionName: actionName, moveChange: (before, after))
    }

    func commitSelectedPixelsTransform(_ layer: PaintLayer?, to destination: SelectionOutline?, actionName: String) {
        var replacement: LayerStack?
        if let layer, var next = stack {
            next.layers[next.active] = layer
            replacement = next
        }
        applyEdit(replacingStack: replacement, actionName: actionName,
                  selectionChange: (editor?.canvas.selectionOutline, destination),
                  moveChange: (editor?.canvas.move, nil))
    }

    func applyEdit(replacingStack replacement: LayerStack? = nil, actionName: String,
                           selectionChange: (before: SelectionOutline?, after: SelectionOutline?)? = nil,
                           moveChange: (before: CanvasView.MoveSession?, after: CanvasView.MoveSession?)? = nil,
                           rasterUndo: RasterHistoryPatch? = nil) {
        guard let previous = stack else { return }
        // A single UI event can finish a floating selection and then make another edit.
        let startsGroup = undoManager?.groupingLevel == 0
        if startsGroup { undoManager?.beginUndoGrouping() }
        let previousStack = replacement == nil || rasterUndo != nil ? nil : previous
        undoManager?.registerUndo(withTarget: self) { document in
            if let rasterUndo {
                guard let stack = document.stack, let restored = rasterUndo.applying(to: stack) else { return }
                document.applyEdit(replacingStack: restored.stack, actionName: actionName,
                                   rasterUndo: restored.inverse)
            } else {
                document.applyEdit(replacingStack: previousStack, actionName: actionName,
                                   selectionChange: selectionChange.map { ($0.after, $0.before) },
                                   moveChange: moveChange.map { ($0.after, $0.before) })
            }
        }
        undoManager?.setActionName(actionName)
        undoManager?.setActionIsDiscardable(replacement == nil)
        let isUndoing = undoManager?.isUndoing == true
        let isRedoing = undoManager?.isRedoing == true
        if isUndoing {
            historyPosition -= 1
        } else if isRedoing {
            historyPosition += 1
        } else {
            historyEntries.removeLast(historyEntries.count - historyPosition - 1)
            historyEntries.append(actionName)
            historyPosition = historyEntries.count - 1
        }
        if let replacement { stack = replacement }
        if let move = moveChange?.after { stack?.active = move.layerIndex }
        if replacement != nil || previous.active != stack?.active {
            let oldImage = previous.activeLayer.image
            editor?.refreshImage(clearSelection: oldImage.width != image?.width || oldImage.height != image?.height)
        }
        if let selectionChange { editor?.canvas.setSelection(selectionChange.after) }
        editor?.canvas.restoreMove(moveChange?.after)
        if startsGroup { undoManager?.endUndoGrouping() }
        if !isUndoing && !isRedoing { editor?.updateHistory(undoManager) }
    }

    @objc func undoStroke(_ sender: Any?) {
        editor?.canvas.finishLiveEdit()
        editor?.canvas.cancelEditingGesture()
        undoManager?.undo()
        editor?.updateHistory(undoManager)
    }

    @objc func redoStroke(_ sender: Any?) {
        guard editor?.canvas.hasLiveEditChange != true else { return }
        editor?.canvas.cancelEditingGesture()
        undoManager?.redo()
        editor?.updateHistory(undoManager)
    }

    func goToHistoryEntry(_ position: Int) {
        guard historyEntries.indices.contains(position), let undoManager else { return }
        editor?.canvas.cancelEditingGesture()
        if position < historyPosition {
            for _ in position..<historyPosition where undoManager.canUndo { undoManager.undo() }
        } else {
            for _ in historyPosition..<position where undoManager.canRedo { undoManager.redo() }
        }
        editor?.updateHistory(undoManager)
    }

    @objc func toggleUtilityPanel(_ sender: NSMenuItem) {
        if let kind = UtilityPanels.Kind(rawValue: sender.tag) { editor?.togglePanel(kind) }
    }

    @objc func resetColorsPanel(_ sender: Any?) { editor?.resetColorsPanel() }

    @objc func resetUtilityPanels(_ sender: Any?) { editor?.resetPanels() }

    @objc func toggleWorkspaceRulers(_ sender: Any?) { editor?.toggleRulers() }

    @objc func toggleWorkspaceGrid(_ sender: Any?) { editor?.toggleGrid() }

    @objc func zoomWorkspace(_ sender: NSMenuItem) {
        guard let canvas = editor?.canvas, let command = WorkspaceZoom.Command(rawValue: sender.tag) else { return }
        command.perform(on: canvas)
    }

    @objc func changeWorkspaceUnits(_ sender: NSMenuItem) {
        guard let units = WorkspaceUnits(rawValue: sender.tag) else { return }
        editor?.setMeasurementUnits(units)
    }

    @objc func layerCommand(_ sender: NSMenuItem) {
        guard let command = LayerCommand(rawValue: sender.tag), let stack else { return }
        switch command {
        case .add: addLayer()
        case .selectTop: selectLayer(stack.layers.count - 1)
        case .selectAbove: selectLayer(stack.active + 1)
        case .selectBelow: selectLayer(stack.active - 1)
        case .selectBottom: selectLayer(0)
        case .toggleVisibility: setLayerVisibility(!stack.activeLayer.isVisible, at: stack.active)
        case .moveToTop: reorderLayer(at: stack.active, to: stack.layers.count - 1)
        case .moveUp: moveLayer(by: 1)
        case .moveDown: moveLayer(by: -1)
        case .moveToBottom: reorderLayer(at: stack.active, to: 0)
        case .delete: deleteLayer()
        case .duplicate: duplicateLayer()
        case .mergeDown: mergeLayerDown()
        case .importFromFile: showImportPanel()
        case .properties: showLayerProperties()
        }
    }

    @objc func exportPNG(_ sender: Any?) { showExportPanel(fixedFormat: .png) }
    @objc func exportImage(_ sender: Any?) { showExportPanel() }

    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        editor?.canvas.finishSelection()
        guard let stack, let image = stack.flattenedLayer()?.image else { throw CocoaError(.fileWriteUnknown) }
        let resolution = stack.resolution ?? .standard
        let size = NSSize(width: Double(image.width) * 72 / resolution.horizontal,
                          height: Double(image.height) * 72 / resolution.vertical)
        let view = NSImageView(frame: NSRect(origin: .zero, size: size))
        view.image = NSImage(cgImage: image, size: size)
        view.imageScaling = .scaleAxesIndependently

        let info = printInfo.copy() as! NSPrintInfo
        for (key, value) in printSettings { info.dictionary()[key] = value }
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = displayName
        return operation
    }

    private func showExportPanel(fixedFormat: RasterFormat? = nil) {
        guard !hasBackgroundJob else { return }
        editor?.canvas.finishSelection()
        guard let window = windowForSheet, window.attachedSheet == nil, let stack else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileURL?.deletingPathExtension().lastPathComponent ?? displayName
        panel.directoryURL = fileURL?.deletingLastPathComponent()
        panel.allowsOtherFileTypes = false
        let options = ExportFormatPicker(panel: panel, formats: fixedFormat.map { [$0] } ?? RasterFormat.writable)
        panel.beginSheetModal(for: window) { [weak self, weak window] response in
            guard response == .OK, let url = panel.url else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, window.attachedSheet == nil, windowForSheet === window else { return }
                let configuration = ExportOptionsPanel(snapshot: stack, format: options.format)
                window.beginSheet(configuration) { [weak self] response in
                    configuration.stopPreview()
                    guard response == .OK, let data = configuration.encodedData else { return }
                    DispatchQueue.main.async { [weak self] in
                        self?.writeExport(to: url) { data }
                    }
                }
                configuration.updatePreview()
            }
        }
    }

    func export(_ snapshot: LayerStack, to url: URL, as format: RasterFormat, quality: Double) {
        writeExport(to: url) { try PaintFiles.rasterData(snapshot, as: format, quality: quality) }
    }

    private func writeExport(to url: URL, makeData: @escaping () throws -> Data) {
        runDocumentJob(title: "Exporting…") {
            try makeData().write(to: url, options: .atomic)
        } commit: { _, _ in }
    }

    func runDocumentJob<Value>(title: String, work: @escaping () throws -> Value,
                               commit: @escaping (PaintDocument, Value) -> Void) {
        guard activeJob == nil else { return }
        let job = DocumentJob(title: title, window: windowForSheet)
        activeJob = job
        job.run(work) { [weak self, weak job] result in
            guard let self, let job, activeJob === job else { return }
            job.dismiss()
            activeJob = nil
            switch result {
            case .success(let value): commit(self, value)
            case .failure(let error): presentError(error)
            }
            for request in job.closeRequests { request() }
        }
    }

    func canCommitDocumentJob(revision: Int, selection: SelectionOutline?) -> Bool {
        let canvas = editor?.canvas
        guard stackRevision == revision, canvas?.selectionOutline == selection,
              canvas?.hasLiveEditChange != true, canvas?.hasPendingPixelEdit != true else {
            presentError(CocoaError(.fileReadUnknown, userInfo: [
                NSLocalizedDescriptionKey: "The document changed while the operation was running."
            ]))
            return false
        }
        return true
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(applyAdjustment(_:)), #selector(applyEffect(_:)), #selector(applyTextSourceEffect(_:)):
            return canFilterActiveLayer
        case #selector(applyImageSourceEffect(_:)):
            guard canFilterActiveLayer, let effect = ImageSourceEffect(rawValue: item.tag) else { return false }
            return effect != .applyAlphaMask || (stack?.layers.count ?? 0) > 1
        case #selector(showColorProfile(_:)): return stack != nil && windowForSheet?.attachedSheet == nil
        case #selector(rotateZoomLayer(_:)): return canFilterActiveLayer
        case #selector(printDocument(_:)): return stack != nil && !hasBackgroundJob && windowForSheet?.attachedSheet == nil
        case #selector(repeatEffect(_:)): return validateRepeatEffect(item as? NSMenuItem)
        case #selector(selectAllPixels(_:)): return editor != nil && image != nil
        case #selector(invertPixelSelection(_:)): return editor?.canvas.copyableOutline != nil
        case #selector(eraseSelectedPixels(_:)), #selector(fillSelectedPixels(_:)):
            if editingTextView != nil { return true }
            return stack?.activeLayer.isVisible == true && editor?.canvas.copyableOutline != nil
        case #selector(toggleWorkspaceRulers(_:)):
            (item as? NSMenuItem)?.state = editor?.showsRulers == true ? .on : .off
            return editor != nil
        case #selector(toggleWorkspaceGrid(_:)):
            (item as? NSMenuItem)?.state = editor?.showsGrid == true ? .on : .off
            return editor != nil
        case #selector(zoomWorkspace(_:)):
            guard image != nil, let canvas = editor?.canvas, let item = item as? NSMenuItem,
                  let command = WorkspaceZoom.Command(rawValue: item.tag) else { return false }
            return command.isAvailable(for: canvas)
        case #selector(changeWorkspaceUnits(_:)):
            guard let editor, let item = item as? NSMenuItem else { return false }
            item.state = editor.measurementUnits.rawValue == item.tag ? .on : .off
            return true
        case #selector(undoStroke(_:)): return undoManager?.canUndo == true || editor?.canvas.hasLiveEditChange == true
        case #selector(redoStroke(_:)): return undoManager?.canRedo == true && editor?.canvas.hasLiveEditChange != true
        case #selector(cropSelection(_:)): return editor?.canvas.cropRect != nil
        case #selector(copySelection(_:)): return editor?.canvas.copyableOutline != nil
        case #selector(cut(_:)), #selector(copy(_:)):
            if let input = editingTextView { return input.selectedRange().length > 0 }
            return item.action == #selector(cut(_:))
                ? editor?.canvas.copyableOutline != nil : editor?.canvas.canCopyPixels == true
        case #selector(copyFlattened(_:)): return editor?.canvas.canCopyPixels == true
        case #selector(paste(_:)):
            if editingTextView != nil { return NSPasteboard.general.string(forType: .string) != nil }
            return stack?.activeLayer.isVisible == true
                && NSPasteboard.general.availableType(from: Self.pixelClipboardTypes) != nil
        case #selector(pasteIntoNewLayer(_:)): return stack?.canDuplicate == true
            && NSPasteboard.general.availableType(from: Self.pixelClipboardTypes) != nil
        case #selector(pasteIntoNewImage(_:)): return NSPasteboard.general.availableType(from: Self.pixelClipboardTypes) != nil
        case #selector(imageCommand(_:)), #selector(flipLayerHorizontal(_:)), #selector(flipLayerVertical(_:)),
             #selector(rotateLayer180(_:)),
             #selector(exportImage(_:)), #selector(exportPNG(_:)):
            return !hasBackgroundJob && stack != nil && windowForSheet?.attachedSheet == nil
        case #selector(pasteSelection(_:)):
            guard editor != nil, let text = NSPasteboard.general.string(forType: .string) else { return false }
            return clipboardOutline(from: text) != nil
        case #selector(deselect(_:)):
            guard let canvas = editor?.canvas else { return false }
            return canvas.imageSelection != nil || canvas.hasPendingMove || canvas.hasPendingFloodEdit ||
                canvas.hasPendingGradient || canvas.hasPendingText
        case #selector(flattenLayers(_:)): return stack.map { $0.layers.count > 1 } ?? false
        case #selector(resetColorsPanel(_:)): return editor != nil
        case #selector(toggleUtilityPanel(_:)):
            if let menuItem = item as? NSMenuItem, let kind = UtilityPanels.Kind(rawValue: menuItem.tag) {
                menuItem.state = editor?.isPanelShown(kind) == true ? .on : .off
            }
            return editor != nil
        case #selector(layerCommand(_:)):
            guard let stack, let menuItem = item as? NSMenuItem,
                  let command = LayerCommand(rawValue: menuItem.tag) else { return false }
            switch command {
            case .add: return stack.canDuplicate
            case .selectTop, .selectAbove, .moveToTop, .moveUp: return stack.active < stack.layers.count - 1
            case .selectBottom, .selectBelow, .moveToBottom, .moveDown: return stack.active > 0
            case .toggleVisibility:
                menuItem.title = stack.activeLayer.isVisible ? "Hide Layer" : "Show Layer"
                return true
            case .delete: return stack.layers.count > 1
            case .duplicate: return stack.canDuplicate
            case .mergeDown: return stack.canMergeDown
            case .importFromFile: return stack.canDuplicate && windowForSheet?.attachedSheet == nil
            case .properties: return windowForSheet?.attachedSheet == nil
            }
        default: return super.validateUserInterfaceItem(item)
        }
    }

    private static func isProject(_ type: String?) -> Bool {
        type == projectType || type == projectContentType.identifier
    }

    override func writableTypes(for saveOperation: NSDocument.SaveOperationType) -> [String] {
        [Self.projectType]
    }

    override func fileNameExtension(forType typeName: String, saveOperation: NSDocument.SaveOperationType) -> String? {
        if Self.isProject(typeName) { return "pdn" }
        return super.fileNameExtension(forType: typeName, saveOperation: saveOperation)
    }

    override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        guard super.prepareSavePanel(savePanel) else { return false }
        savePanel.allowedContentTypes = [Self.projectContentType]
        savePanel.allowsOtherFileTypes = false
        return true
    }

    override func save(withDelegate delegate: Any?, didSave selector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        editor?.canvas.finishSelection()
        if fileURL != nil && !Self.isProject(fileType) {
            runModalSavePanel(for: .saveAsOperation, delegate: delegate, didSave: selector, contextInfo: contextInfo)
        } else {
            super.save(withDelegate: delegate, didSave: selector, contextInfo: contextInfo)
        }
    }

    override func saveAs(_ sender: Any?) {
        editor?.canvas.finishSelection()
        super.saveAs(sender)
    }

    override func canClose(withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?,
                           contextInfo: UnsafeMutableRawPointer?) {
        if let activeJob {
            activeJob.closeRequests.append { [weak self] in
                self?.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
            }
            return
        }
        editor?.canvas.finishSelection()
        super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
    }

    override func read(from data: Data, ofType typeName: String) throws {
        if Self.isProject(typeName) {
            stack = try PDNFile.read(data)
        } else if typeName == "Bitmap Image" || typeName == "PNG Image" || RasterFormat(rawValue: typeName) != nil {
            let format = typeName == "PNG Image" ? .png : RasterFormat(rawValue: typeName)
            let raster = try PaintFiles.decodeRaster(data, expected: format)
            let layer = PaintLayer(name: "Background", image: raster.image, isBackground: true)
            stack = LayerStack(layers: [layer], active: 0, metadata: raster.resolution?.updating(raster.metadata) ?? raster.metadata,
                               colorProfile: raster.colorProfile)
        } else {
            throw CocoaError(.fileReadUnknown)
        }
        undoManager?.removeAllActions()
        historyEntries = ["Open Image"]
        historyPosition = 0
        editor?.refreshImage(clearSelection: true)
        editor?.canvas.restoreMove(nil)
        editor?.updateHistory(undoManager)
    }

    override func data(ofType typeName: String) throws -> Data {
        guard let stack, Self.isProject(typeName) else { throw CocoaError(.fileWriteUnknown) }
        return try PDNFile.write(stack)
    }

    static func newImage(width: Int, height: Int, resolution: ImageResolution) -> PaintDocument? {
        guard let stack = newImageStack(width: width, height: height, resolution: resolution) else { return nil }
        let document = PaintDocument()
        document.fileType = projectType
        document.stack = stack
        return document
    }

    private static func newImageStack(width: Int, height: Int, resolution: ImageResolution) -> LayerStack? {
        guard LayerStack.supportsCanvas(width: width, height: height) else { return nil }
        let pixels = Data(repeating: 255, count: width * height * 4)
        guard let image = BGRA8.image(from: pixels, width: width, height: height) else { return nil }
        let layer = PaintLayer(name: "Background", image: image, isBackground: true, pdnPixels: pixels)
        return LayerStack(layers: [layer], active: 0, metadata: resolution.updating([]))
    }

    override func makeWindowControllers() {
        guard editor == nil else { return }
        if stack == nil {
            stack = Self.newImageStack(width: NewImageCommand.defaultWidth, height: NewImageCommand.defaultHeight,
                                       resolution: .standard)
        }
        undoManager?.levelsOfUndo = 0
        undoManager?.groupsByEvent = false
        editor = EditorView(document: self)
        editor?.refreshImage()
    }

    override func showWindows() {
        makeWindowControllers()
        WorkspaceDocuments.shared.show(self)
    }

    override func close() {
        activeJob?.dismiss()
        activeJob = nil
        WorkspaceDocuments.shared.remove(self)
        super.close()
    }
}
