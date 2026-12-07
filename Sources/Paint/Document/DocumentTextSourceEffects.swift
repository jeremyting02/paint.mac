import AppKit

extension PaintDocument {
    @objc func applyTextSourceEffect(_ sender: NSMenuItem) {
        guard canFilterActiveLayer, let effect = TextSourceEffect(rawValue: sender.tag), let window = windowForSheet
        else { return }
        let alert = NSAlert()
        alert.messageText = effect.title
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")

        let form = NSStackView()
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 8
        let multiline = effect == .text
        form.frame.size = NSSize(width: 300, height: CGFloat(effect.prompts.count) * 46 + (multiline ? 78 : 0))
        var firstInput: NSView?
        let fields = zip(effect.prompts, effect.defaults).enumerated().map { index, input -> () -> String in
            let (label, defaultValue) = input
            form.addArrangedSubview(NSTextField(labelWithString: label))
            if multiline, index == 0 {
                let scroll = NSTextView.scrollableTextView()
                guard let text = scroll.documentView as? NSTextView else { preconditionFailure("Missing text view") }
                text.setAccessibilityLabel(label)
                text.isRichText = false
                text.font = .systemFont(ofSize: NSFont.systemFontSize)
                text.string = defaultValue
                form.addArrangedSubview(scroll)
                scroll.widthAnchor.constraint(equalToConstant: 300).isActive = true
                scroll.heightAnchor.constraint(equalToConstant: 104).isActive = true
                firstInput = text
                return { text.string }
            }
            let field = NSTextField(string: defaultValue)
            field.setAccessibilityLabel(label)
            field.placeholderString = label
            form.addArrangedSubview(field)
            field.widthAnchor.constraint(equalToConstant: 300).isActive = true
            if index == 0 { firstInput = field }
            return { field.stringValue }
        }
        alert.accessoryView = form
        alert.window.initialFirstResponder = firstInput
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            guard let filter = effect.filter(fields: fields.map { $0() }) else {
                let message = effect == .chart ? "Enter 1–64 finite numbers separated by commas."
                    : "Enter text within the supported length."
                let error = CocoaError(.formatting, userInfo: [NSLocalizedDescriptionKey: message])
                presentError(error)
                return
            }
            DispatchQueue.main.async { [weak self] in self?.showFilter(filter) }
        }
    }
}
