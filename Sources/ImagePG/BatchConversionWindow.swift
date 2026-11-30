import AppKit

final class BatchConversionWindow: NSWindowController {
    private let sourcePath = NSTextField(labelWithString: "")
    private let outputPath = NSTextField(labelWithString: "")
    private let sourceButton = NSButton(title: L("Choose…"), target: nil, action: #selector(chooseSource(_:)))
    private let outputButton = NSButton(title: L("Choose…"), target: nil, action: #selector(chooseOutput(_:)))
    private let formats = NSStackView()
    private let target = NSPopUpButton()
    private let convertButton = NSButton(title: L("Convert"), target: nil, action: #selector(convert(_:)))
    private let closeButton = NSButton(title: L("Cancel"), target: nil, action: #selector(endSheet(_:)))
    private let finderButton = NSButton(title: L("Show in Finder"), target: nil, action: #selector(showOutput(_:)))
    private let formArea = NSView()
    private let statusArea = NSView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private let details = NSTextView.scrollableTextView()
    private let outputFormats = ImageProcessing.writableExtensions.filter(ImageProcessing.canWrite)
    private var sourceFolder: URL?
    private var customOutputFolder: URL?
    private var filesByFormat: [String: [URL]] = [:]
    private var formatButtons: [String: NSButton] = [:]
    private(set) var isConverting = false

    private var outputFolder: URL? {
        customOutputFolder ?? sourceFolder?.appendingPathComponent(L("Converted Images Folder"), isDirectory: true)
    }

    private var targetFormat: String? {
        let index = target.indexOfSelectedItem
        return outputFormats.indices.contains(index) ? outputFormats[index] : nil
    }

    init() {
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 425),
                             styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: sheet)
        sheet.title = L("Batch Convert Images")
        sheet.titleVisibility = .hidden
        sheet.titlebarAppearsTransparent = true
        setupContent(sheet.contentView!)
        sheet.autorecalculatesKeyViewLoop = true
        sheet.initialFirstResponder = sourceButton
        sheet.defaultButtonCell = convertButton.cell as? NSButtonCell
        updatePaths()
        showFormatMessage(L("Choose a folder to see its image formats."))
        updateSelection()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupContent(_ content: NSView) {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.widthAnchor.constraint(equalToConstant: 38).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 38).isActive = true
        let title = NSTextField(labelWithString: L("Batch Convert Images"))
        title.font = .systemFont(ofSize: 19, weight: .semibold)
        let header = NSStackView(views: [icon, title])
        header.alignment = .centerY

        let divider = NSBox()
        divider.boxType = .separator
        let footer = NSStackView(views: [closeButton, convertButton])
        footer.alignment = .centerY
        for button in [sourceButton, outputButton, convertButton, closeButton, finderButton] { button.target = self }
        sourceButton.setAccessibilityLabel(L("Choose source folder"))
        outputButton.setAccessibilityLabel(L("Choose output folder"))
        convertButton.bezelColor = .controlAccentColor
        convertButton.keyEquivalent = "\r"
        closeButton.keyEquivalent = "\u{1b}"
        finderButton.isHidden = true

        let body = NSView()
        for view in [header, body, divider, footer, finderButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            header.topAnchor.constraint(equalTo: content.topAnchor, constant: 22),
            body.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            body.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 18),
            body.bottomAnchor.constraint(equalTo: divider.topAnchor, constant: -12),
            divider.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),
            footer.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            finderButton.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            finderButton.centerYAnchor.constraint(equalTo: footer.centerYAnchor)
        ])
        for view in [formArea, statusArea] {
            view.translatesAutoresizingMaskIntoConstraints = false
            body.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: body.leadingAnchor), view.trailingAnchor.constraint(equalTo: body.trailingAnchor),
                view.topAnchor.constraint(equalTo: body.topAnchor), view.bottomAnchor.constraint(equalTo: body.bottomAnchor)
            ])
        }
        setupForm()
        setupStatus()
    }

    private func setupForm() {
        let list = NSScrollView()
        list.borderType = .bezelBorder
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        list.setAccessibilityLabel(L("Input formats"))
        list.heightAnchor.constraint(equalToConstant: 126).isActive = true
        formats.orientation = .vertical
        formats.alignment = .leading
        formats.spacing = 0
        formats.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        list.documentView = formats
        formats.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            formats.topAnchor.constraint(equalTo: list.contentView.topAnchor),
            formats.leadingAnchor.constraint(equalTo: list.contentView.leadingAnchor),
            formats.widthAnchor.constraint(equalTo: list.contentView.widthAnchor)
        ])

        target.addItems(withTitles: outputFormats.map { $0.uppercased() })
        target.target = self
        target.action = #selector(selectionChanged(_:))
        target.setAccessibilityLabel(L("Target format"))
        target.widthAnchor.constraint(greaterThanOrEqualToConstant: 125).isActive = true

        let hint = NSTextField(wrappingLabelWithString: L("Conversion creates new copies. Files with matching names are skipped."))
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        let output = NSStackView(views: [folderRow(outputPath, outputButton), hint])
        output.orientation = .vertical
        output.alignment = .leading
        output.spacing = 5
        output.arrangedSubviews.forEach { $0.widthAnchor.constraint(equalTo: output.widthAnchor).isActive = true }

        let grid = NSGridView(views: [
            [fieldLabel(L("Source folder")), folderRow(sourcePath, sourceButton)],
            [fieldLabel(L("Input formats")), list],
            [fieldLabel(L("Target format")), target],
            [fieldLabel(L("Output folder")), output]
        ])
        grid.columnSpacing = 16
        grid.rowSpacing = 10
        grid.rowAlignment = .none
        grid.yPlacement = .top
        grid.column(at: 0).width = 144
        grid.column(at: 1).xPlacement = .fill
        grid.cell(for: target)?.xPlacement = .leading
        grid.translatesAutoresizingMaskIntoConstraints = false
        formArea.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: formArea.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: formArea.trailingAnchor),
            grid.topAnchor.constraint(equalTo: formArea.topAnchor),
            grid.bottomAnchor.constraint(lessThanOrEqualTo: formArea.bottomAnchor)
        ])
    }

    private func folderRow(_ path: NSTextField, _ button: NSButton) -> NSView {
        path.lineBreakMode = .byTruncatingMiddle
        path.setContentHuggingPriority(.defaultLow, for: .horizontal)
        path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        path.drawsBackground = true
        path.backgroundColor = .textBackgroundColor
        path.isBezeled = true
        path.bezelStyle = .roundedBezel
        let row = NSStackView(views: [path, button])
        row.alignment = .centerY
        row.distribution = .fill
        return row
    }

    private func fieldLabel(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        return label
    }

    private func setupStatus() {
        let stack = NSStackView(views: [status, progress, details])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        statusArea.addSubview(stack)
        progress.isIndeterminate = false
        progress.setAccessibilityLabel(L("Conversion progress"))
        details.borderType = .bezelBorder
        details.hasVerticalScroller = true
        if let text = details.documentView as? NSTextView {
            text.isEditable = false
            text.font = .systemFont(ofSize: NSFont.systemFontSize)
            text.textContainerInset = NSSize(width: 6, height: 6)
        }
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: statusArea.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: statusArea.trailingAnchor),
            stack.topAnchor.constraint(equalTo: statusArea.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: statusArea.bottomAnchor),
            status.widthAnchor.constraint(equalTo: stack.widthAnchor),
            progress.widthAnchor.constraint(equalTo: stack.widthAnchor),
            details.widthAnchor.constraint(equalTo: stack.widthAnchor),
            details.heightAnchor.constraint(equalToConstant: 195)
        ])
        statusArea.isHidden = true
    }

    private func updatePaths() {
        sourcePath.stringValue = sourceFolder?.lastPathComponent ?? L("No folder selected")
        sourcePath.toolTip = sourceFolder?.path
        if customOutputFolder == nil, let sourceFolder, let outputFolder {
            outputPath.stringValue = sourceFolder.lastPathComponent + " / " + outputFolder.lastPathComponent
        } else {
            outputPath.stringValue = outputFolder?.lastPathComponent ?? L("No folder selected")
        }
        outputPath.toolTip = outputFolder?.path
        outputButton.isEnabled = sourceFolder != nil
    }

    @objc private func chooseSource(_ sender: Any?) {
        chooseFolder(title: L("Choose source folder"), startingAt: sourceFolder, canCreate: false) { [weak self] folder in
            self?.loadSource(folder)
        }
    }

    @objc private func chooseOutput(_ sender: Any?) {
        chooseFolder(title: L("Choose output folder"), startingAt: customOutputFolder ?? sourceFolder, canCreate: true) { [weak self] folder in
            self?.customOutputFolder = folder
            self?.updatePaths()
        }
    }

    private func chooseFolder(title: String, startingAt folder: URL?, canCreate: Bool, chosen: @escaping (URL) -> Void) {
        guard let window, !isConverting else { return }
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = L("Select")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = canCreate
        panel.directoryURL = folder
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url { chosen(url) }
        }
    }

    func loadSource(_ folder: URL) {
        sourceFolder = folder
        filesByFormat = [:]
        sourceButton.isEnabled = false
        updatePaths()
        showFormatMessage(L("Scanning for images…"))
        updateSelection()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try BatchConversion.scan(folder) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.sourceButton.isEnabled = true
                switch result {
                case .success(let files):
                    self.filesByFormat = files
                    self.showFormats()
                case .failure(let error):
                    self.showFormatMessage(L("The source folder could not be read."), help: error.localizedDescription)
                }
                self.updateSelection()
            }
        }
    }

    private func clearFormats() {
        for view in formats.arrangedSubviews { view.removeFromSuperview() }
        formatButtons.removeAll()
    }

    private func showFormatMessage(_ title: String, help: String? = nil) {
        clearFormats()
        let label = NSTextField(wrappingLabelWithString: title)
        label.textColor = .secondaryLabelColor
        label.toolTip = help
        addFormatRow(label)
    }

    private func addFormatRow(_ row: NSView) {
        formats.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: formats.widthAnchor, constant: -16).isActive = true
    }

    private func showFormats() {
        guard !filesByFormat.isEmpty else { showFormatMessage(L("No supported images found in this folder.")); return }
        clearFormats()
        for format in filesByFormat.keys.sorted() {
            let count = filesByFormat[format, default: []].count
            let check = NSButton(checkboxWithTitle: format.uppercased(), target: self, action: #selector(selectionChanged(_:)))
            check.setAccessibilityLabel(L("%@, files: %d", format.uppercased(), count))
            formatButtons[format] = check
            let number = NSTextField(labelWithString: String(count))
            number.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            number.textColor = .secondaryLabelColor
            number.setAccessibilityElement(false)
            let row = NSStackView(views: [check, NSView(), number])
            row.alignment = .centerY
            row.heightAnchor.constraint(equalToConstant: 27).isActive = true
            addFormatRow(row)
        }
    }

    private var selectedFormats: [String] {
        formatButtons.compactMap { format, button in button.state == .on && button.isEnabled ? format : nil }
    }

    @objc private func selectionChanged(_ sender: Any?) { updateSelection() }

    private func updateSelection() {
        for (format, button) in formatButtons {
            button.isEnabled = format != targetFormat
            button.toolTip = button.isEnabled ? nil : L("Already in the target format")
        }
        let count = selectedFormats.reduce(0) { $0 + filesByFormat[$1, default: []].count }
        convertButton.title = count == 0 ? L("Convert") : L("Convert files (%d)", count)
        convertButton.isEnabled = count > 0 && targetFormat != nil && outputFolder != nil
    }

    @objc private func convert(_ sender: Any?) {
        guard !isConverting, let targetFormat, let outputFolder else { return }
        let files = selectedFormats.flatMap { filesByFormat[$0, default: []] }
        guard !files.isEmpty else { return }
        isConverting = true
        formArea.isHidden = true
        statusArea.isHidden = false
        closeButton.isEnabled = false
        convertButton.isHidden = true
        window?.defaultButtonCell = nil
        details.isHidden = true
        progress.minValue = 0
        progress.maxValue = Double(files.count)
        progress.doubleValue = 0
        status.stringValue = L("Converting images… %d of %d", 0, files.count)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var lastUpdate = DispatchTime.now()
            let result = Result {
                try BatchConversion.convert(files, to: outputFolder, format: targetFormat) { completed in
                    let now = DispatchTime.now()
                    guard now.uptimeNanoseconds - lastUpdate.uptimeNanoseconds >= 100_000_000 else { return }
                    lastUpdate = now
                    DispatchQueue.main.async { [weak self] in
                        self?.progress.doubleValue = Double(completed)
                        self?.status.stringValue = L("Converting images… %d of %d", completed, files.count)
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in self?.showResult(result) }
        }
    }

    private func showResult(_ result: Result<BatchConversion.Summary, Error>) {
        isConverting = false
        progress.isHidden = true
        closeButton.title = L("Close")
        closeButton.isEnabled = true
        closeButton.keyEquivalent = "\r"
        window?.defaultButtonCell = closeButton.cell as? NSButtonCell
        window?.makeFirstResponder(closeButton)
        switch result {
        case .success(let summary):
            let counts = [L("Converted: %d", summary.converted), L("Skipped: %d", summary.skipped.count), L("Failed: %d", summary.failed.count)]
            status.stringValue = counts.joined(separator: "    ")
            finderButton.isHidden = false
            if !summary.skipped.isEmpty || !summary.failed.isEmpty {
                var sections: [String] = []
                if !summary.skipped.isEmpty {
                    let names = summary.skipped.map { L("%@ → %@", $0.source, $0.destination) }
                    sections.append(([L("Skipped because the output already exists")] + names).joined(separator: "\n"))
                }
                if !summary.failed.isEmpty { sections.append(([L("Could not convert")] + summary.failed).joined(separator: "\n")) }
                (details.documentView as? NSTextView)?.string = sections.joined(separator: "\n\n")
                details.isHidden = false
            }
        case .failure(let error):
            status.stringValue = L("The output folder could not be prepared.") + "\n" + error.localizedDescription
        }
    }

    @objc private func showOutput(_ sender: Any?) {
        if let outputFolder { NSWorkspace.shared.open(outputFolder) }
    }

    @objc private func endSheet(_ sender: Any?) {
        guard !isConverting, let window else { return }
        window.sheetParent?.endSheet(window)
    }

    override func cancelOperation(_ sender: Any?) { endSheet(sender) }
}
