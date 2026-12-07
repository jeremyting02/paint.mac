import AppKit

extension PaintDocument {
    private static var lastEffect: (filter: RasterFilter, values: [Double])?

    var canFilterActiveLayer: Bool {
        !hasBackgroundJob && stack?.activeLayer.isVisible == true && windowForSheet?.attachedSheet == nil
    }

    @objc func applyAdjustment(_ sender: NSMenuItem) {
        guard RasterFilter.adjustments.indices.contains(sender.tag) else { return }
        let filter = RasterFilter.adjustments[sender.tag]
        if filter.title == RasterFilter.transparencyAdjustment.title {
            let secondary = editor?.canvas.secondaryColor.usingColorSpace(.sRGB)?.cgColor
            let inWorkingSpace = stack.flatMap { stack in
                secondary?.converted(to: stack.workingColorSpace, intent: .defaultIntent, options: nil)
            }
            showFilter(RasterFilter.transparencyAdjustment(fill: inWorkingSpace))
        } else {
            showFilter(filter)
        }
    }

    @objc func applyEffect(_ sender: NSMenuItem) {
        guard RasterFilter.effects.indices.contains(sender.tag) else { return }
        showFilter(RasterFilter.effects[sender.tag])
    }

    func validateRepeatEffect(_ item: NSMenuItem?) -> Bool {
        item?.title = Self.lastEffect.map { "Repeat \($0.filter.title)" } ?? "Repeat Last Effect"
        return canFilterActiveLayer && Self.lastEffect != nil
    }

    @objc func repeatEffect(_ sender: Any?) {
        guard canFilterActiveLayer, let last = Self.lastEffect, checkFilterSelection(last.filter) else { return }
        editor?.canvas.finishSelection()
        guard let stack, stack.activeLayer.isVisible else { return }
        let layer = stack.activeLayer
        let layerIndex = stack.active
        let selection = editor?.canvas.selectionOutline
        let revision = stackRevision
        runDocumentJob(title: "Applying \(last.filter.title)…") {
            guard let input = RasterFilter.Input(layer: layer, selection: selection, layerIndex: layerIndex),
                  let output = input.render(last.filter, values: last.values) else {
                throw CocoaError(.fileReadUnknown, userInfo: [
                    NSLocalizedDescriptionKey: "Could not apply \(last.filter.title)."
                ])
            }
            return (input: input, layer: output)
        } commit: { document, result in
            guard document.canCommitDocumentJob(revision: revision, selection: selection) else { return }
            document.commitFilter(last.filter, input: result.input, layer: result.layer, values: last.values)
        }
    }

    func filterInput() -> RasterFilter.Input? {
        editor?.canvas.finishSelection()
        guard let stack, stack.activeLayer.isVisible else { return nil }
        return RasterFilter.Input(layer: stack.activeLayer, selection: editor?.canvas.selectionOutline,
                                  layerIndex: stack.active)
    }

    func showFilter(_ filter: RasterFilter,
                    settingsForRepeat: (([Double]) -> (filter: RasterFilter, values: [Double]))? = nil) {
        guard canFilterActiveLayer, let window = windowForSheet, checkFilterSelection(filter),
              let input = filterInput() else { return }
        if filter.controls.isEmpty && filter.editor == nil {
            applyFilter(filter, input: input, values: [])
            return
        }

        let panel = RasterFilterPanel(filter: filter, input: input)
        panel.preview = { [weak self] layer in
            guard let self, var preview = stack, preview.active == input.layerIndex,
                  preview.activeLayer.image === input.layer.image else { return }
            if let layer { preview.layers[preview.active] = layer }
            editor?.canvas.layerPreview = layer == nil ? nil : preview
        }
        window.beginSheet(panel) { [weak self] response in
            panel.stopPreview()
            self?.editor?.canvas.layerPreview = nil
            guard let self, response == .OK, let layer = panel.result else { return }
            let values = panel.values
            let renderFilter = panel.renderFilter
            let (repeatFilter, repeatValues) = settingsForRepeat?(values) ?? (filter, values)
            if renderFilter.hasPreviewRenderer {
                let revision = stackRevision
                let selection = editor?.canvas.selectionOutline
                runDocumentJob(title: "Applying \(filter.title)…") {
                    guard let output = input.render(renderFilter, values: values) else {
                        throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "Could not apply \(filter.title)."])
                    }
                    return output
                } commit: { document, output in
                    guard document.canCommitDocumentJob(revision: revision, selection: selection) else { return }
                    document.commitFilter(repeatFilter, input: input, layer: output, values: repeatValues)
                }
            } else {
                commitFilter(repeatFilter, input: input, layer: layer, values: repeatValues)
            }
        }
        panel.updatePreview()
    }

    private func checkFilterSelection(_ filter: RasterFilter) -> Bool {
        guard filter.title == SeamCarving.filter.title, editor?.canvas.copyableOutline != nil,
              let window = windowForSheet else { return true }
        let alert = NSAlert()
        alert.messageText = "Deselect before using Seam Carving"
        alert.informativeText = "Seam Carving works on the entire active layer."
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: window, completionHandler: nil)
        return false
    }

    private func applyFilter(_ filter: RasterFilter, input: RasterFilter.Input, values: [Double]) {
        guard let output = input.render(filter, values: values) else {
            presentError(CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "Could not apply \(filter.title)."]))
            return
        }
        commitFilter(filter, input: input, layer: output, values: values)
    }

    func commitFilter(_ filter: RasterFilter, input: RasterFilter.Input, layer: PaintLayer, values: [Double]) {
        guard let stack, stack.active == input.layerIndex, stack.activeLayer.image === input.layer.image,
              stack.activeLayer.pdnPixels == input.layer.pdnPixels else { return }
        if filter.category != nil || RasterFilter.effects.contains(where: { $0.title == filter.title && $0.category == nil }) {
            Self.lastEffect = (filter, values)
        }
        guard stack.activeLayer.image !== layer.image else { return }
        var updated = stack.activeLayer
        updated.image = layer.image
        updated.pdnPixels = layer.pdnPixels
        commitPaintLayer(updated, actionName: filter.title)
    }
}
