import AppKit

final class TinyPNGDropArea: NSView {
    var receive: (([URL]) -> Void)?
    private var isDropTarget = false {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10)
        Theme.canvas.setFill()
        outline.fill()
        if isDropTarget {
            NSColor.controlAccentColor.setStroke()
            outline.lineWidth = 2
        } else {
            NSColor.secondaryLabelColor.setStroke()
            outline.lineWidth = 1
            outline.setLineDash([6, 4], count: 2, phase: 0)
        }
        outline.stroke()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard receive != nil, ImageCanvasView.droppedFiles(sender.draggingPasteboard).contains(where: TinyPNG.accepts) else { return [] }
        isDropTarget = true
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { isDropTarget = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropTarget = false
        guard let receive else { return false }
        receive(ImageCanvasView.droppedFiles(sender.draggingPasteboard))
        return true
    }
}

final class TinyPNGFlow: NSObject, NSTextFieldDelegate {
    private(set) var sheet: NSWindow?
    private var job: Task<Void, Never>?
    private var report: TinyPNG.Report?
    private var selection = TinyPNG.Selection()
    private var protectedFile: URL?
    private var storedKey: String?
    private let drop = TinyPNGDropArea()
    private let list = NSTextView.scrollableTextView()
    private let count = NSTextField(labelWithString: "")
    private let key = NSSecureTextField()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let bar = NSProgressIndicator()
    private let clear = NSButton()
    private let start = NSButton()
    private let cancel = NSButton()
    private let forget = NSButton()
    private let keyControls = NSView()
    var busy: Bool { sheet != nil }
    var running: Bool { job != nil }

    static func picker() -> NSOpenPanel {
        let picker = NSOpenPanel()
        picker.title = L("Optimize with TinyPNG…")
        picker.prompt = L("Select")
        picker.allowedContentTypes = TinyPNG.extensions.compactMap { ImageProcessing.type(for: $0) }
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = true
        return picker
    }

    func begin(_ urls: [URL], window: NSWindow, protectedFile: URL?, readKey: () -> String? = TinyPNGKey.load,
               finished: @escaping ([URL]) -> Void) {
        guard !busy else { return }
        self.protectedFile = protectedFile
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 508),
                             styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        sheet = panel
        panel.title = L("Optimize with TinyPNG…")
        panel.titleVisibility = .hidden
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.backgroundColor = Theme.panel.cgColor
        panel.titlebarAppearsTransparent = true
        layout(panel.contentView!)
        storedKey = readKey()
        key.stringValue = storedKey ?? ""
        add(urls)
        panel.initialFirstResponder = key.stringValue.isEmpty ? key : start
        window.beginSheet(panel) { [weak self] _ in
            guard let self else { return }
            self.key.stringValue = ""
            self.storedKey = nil
            self.sheet = nil
            finished(self.report?.replaced ?? [])
        }
    }

    private func layout(_ view: NSView) {
        func label(_ text: String, _ parent: NSView, _ frame: NSRect, _ size: CGFloat, _ weight: NSFont.Weight) {
            let item = NSTextField(labelWithString: text)
            item.font = .systemFont(ofSize: size, weight: weight)
            item.frame = frame
            parent.addSubview(item)
        }
        func button(_ item: NSButton, _ title: String, _ parent: NSView, _ frame: NSRect, _ action: Selector) {
            item.bezelStyle = .rounded
            item.title = title
            item.frame = frame
            item.target = self
            item.action = action
            parent.addSubview(item)
        }
        label(L("Optimize with TinyPNG…"), view, NSRect(x: 24, y: 455, width: 570, height: 30), 20, .semibold)
        drop.frame = NSRect(x: 24, y: 372, width: 572, height: 72)
        drop.registerForDraggedTypes([.fileURL])
        drop.receive = { [weak self] in self?.add($0) }
        view.addSubview(drop)
        let dropIcon = NSImageView(frame: NSRect(x: 17, y: 22, width: 28, height: 28))
        dropIcon.image = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 22, weight: .medium))
        dropIcon.contentTintColor = .controlAccentColor
        drop.addSubview(dropIcon)
        label(L("Drop images here"), drop, NSRect(x: 57, y: 36, width: 276, height: 22), 15, .semibold)
        label("PNG, JPG, WebP, AVIF", drop, NSRect(x: 57, y: 13, width: 276, height: 18), 12, .regular)
        button(NSButton(), L("Choose files…"), drop, NSRect(x: 349, y: 17, width: 207, height: 36), #selector(pick))
        count.frame = NSRect(x: 24, y: 334, width: 370, height: 23)
        count.font = .systemFont(ofSize: 13, weight: .semibold)
        view.addSubview(count)
        button(clear, L("Clear selection"), view, NSRect(x: 396, y: 327, width: 203, height: 36), #selector(clearAll))
        list.frame = NSRect(x: 24, y: 216, width: 572, height: 109)
        list.hasVerticalScroller = true
        list.borderType = .bezelBorder
        if let text = list.documentView as? NSTextView {
            text.isEditable = false
            text.textContainerInset = NSSize(width: 6, height: 5)
            text.font = .systemFont(ofSize: 12)
            text.unregisterDraggedTypes()
        }
        view.addSubview(list)
        keyControls.frame = NSRect(x: 24, y: 127, width: 572, height: 80)
        view.addSubview(keyControls)
        label(L("API key"), keyControls, NSRect(x: 0, y: 47, width: 130, height: 20), 13, .medium)
        key.frame = NSRect(x: 134, y: 44, width: 436, height: 26)
        key.placeholderString = L("TinyPNG API key")
        key.setAccessibilityLabel(L("TinyPNG API key"))
        key.delegate = self
        keyControls.addSubview(key)
        button(NSButton(), L("Get API key"), keyControls, NSRect(x: 0, y: 1, width: 165, height: 34), #selector(getKey))
        button(NSButton(), L("Import from tinypngapp…"), keyControls, NSRect(x: 169, y: 1, width: 248, height: 34), #selector(importKey))
        button(forget, L("Forget key"), keyControls, NSRect(x: 420, y: 1, width: 151, height: 34), #selector(forgetKey))
        status.frame = NSRect(x: 24, y: 58, width: 572, height: 62)
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        view.addSubview(status)
        bar.frame = NSRect(x: 24, y: 161, width: 572, height: 18)
        bar.isIndeterminate = false
        bar.isHidden = true
        view.addSubview(bar)
        button(cancel, L("Cancel"), view, NSRect(x: 219, y: 14, width: 147, height: 36), #selector(closeOrStop))
        cancel.keyEquivalent = "\u{1b}"
        button(start, "", view, NSRect(x: 366, y: 14, width: 233, height: 36), #selector(optimize))
        start.bezelColor = .controlAccentColor
        // Never start an in-place batch on Return while entering a key.
    }

    func add(_ urls: [URL]) {
        guard !running, report == nil else { return }
        selection.add(urls)
        let counts = Dictionary(grouping: selection.files, by: \.lastPathComponent)
        let names = selection.files.map { file in
            counts[file.lastPathComponent]?.count == 1 ? file.lastPathComponent : file.path
        }
        (list.documentView as? NSTextView)?.string = names.joined(separator: "\n")
        count.stringValue = L("Selected: %d", names.count)
        if selection.ignored > 0 { count.stringValue += "     " + L("Skipped: %d", selection.ignored) }
        status.stringValue = blocked ? L("Save your edits before optimizing this image.") :
            L("TinyPNG receives the selected files. Smaller results replace originals without backups. The verified API key is saved in Keychain.")
        clear.isEnabled = !names.isEmpty || selection.ignored > 0
        start.title = L("Optimize (%d)", names.count)
        updateButtons()
    }

    private var blocked: Bool {
        guard let protectedFile else { return false }
        return selection.files.contains { $0.resolvingSymlinksInPath().path == protectedFile.resolvingSymlinksInPath().path }
    }
    private var apiKey: String { key.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func updateButtons() {
        start.isEnabled = !selection.files.isEmpty && !blocked && !apiKey.isEmpty && !running && report == nil
        forget.isEnabled = storedKey != nil
    }
    func controlTextDidChange(_ obj: Notification) { updateButtons() }

    @objc private func pick() {
        guard let sheet else { return }
        let picker = Self.picker()
        picker.beginSheetModal(for: sheet) { [weak self] response in
            if response == .OK { self?.add(picker.urls) }
        }
    }
    @objc private func clearAll() { selection = TinyPNG.Selection(); add([]) }
    @objc private func getKey() { NSWorkspace.shared.open(URL(string: "https://tinypng.com/developers")!) }
    @objc private func importKey() {
        guard let sheet else { return }
        let picker = NSOpenPanel()
        picker.title = L("Import from tinypngapp…")
        picker.message = L("Select the Settings file from tinypngapp.")
        picker.directoryURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("tinypngapp", isDirectory: true)
        picker.beginSheetModal(for: sheet) { [weak self] response in
            guard let self, response == .OK, let url = picker.url else { return }
            do {
                self.key.stringValue = try TinyPNGKey.imported(from: url)
                self.add([])
            } catch { self.status.stringValue = L("Check your TinyPNG API key.") }
        }
    }
    @objc private func forgetKey() {
        guard TinyPNGKey.forget() else { status.stringValue = L("Keychain is unavailable."); return }
        storedKey = nil
        key.stringValue = ""
        updateButtons()
    }

    @objc private func optimize() {
        guard start.isEnabled, !blocked, !running, let sheet else { return }
        let files = selection.files
        let token = apiKey
        let confirmation = NSAlert()
        confirmation.messageText = L("Replace originals (%d)?", files.count)
        confirmation.informativeText = L("TinyPNG receives the selected files. Smaller results replace originals without backups. The verified API key is saved in Keychain.")
        confirmation.addButton(withTitle: L("Cancel"))
        confirmation.addButton(withTitle: L("Replace originals")).hasDestructiveAction = true
        confirmation.beginSheetModal(for: sheet) { [weak self] response in
            guard let self, response == .alertSecondButtonReturn,
                  self.selection.files == files, !self.blocked else { return }
            self.run(files, key: token)
        }
    }

    private func run(_ files: [URL], key token: String) {
        drop.isHidden = true
        count.frame = NSRect(x: 24, y: 409, width: 572, height: 28)
        list.frame = NSRect(x: 24, y: 198, width: 572, height: 202)
        clear.isHidden = true
        keyControls.isHidden = true
        start.isHidden = true
        bar.isHidden = false
        bar.maxValue = Double(files.count)
        job = Task { @MainActor [self] in
            let result = await TinyPNG.run(files, key: token) { [self] index, name in
                bar.doubleValue = Double(index)
                count.stringValue = L("Optimizing… %d of %d", index + 1, files.count)
                status.stringValue = name
            }
            report = result
            job = nil
            bar.isHidden = true
            count.stringValue = L("Optimized: %d", result.completed) + "     " + L("Failed: %d", result.failed)
            let skipped = files.count - result.completed - result.failed + selection.ignored
            var lines = [L("Skipped: %d", skipped), L("Space saved: %@", ByteCountFormatter.string(fromByteCount: result.saved, countStyle: .file))]
            if let reason = result.stopped { lines.insert(reason, at: 0) }
            if result.verifiedKey && token != storedKey && !TinyPNGKey.store(token) { lines.append(L("Keychain is unavailable.")) }
            status.stringValue = lines.joined(separator: "\n")
            list.frame = NSRect(x: 24, y: 137, width: 572, height: 262)
            (list.documentView as? NSTextView)?.string = result.lines.joined(separator: "\n")
            cancel.title = L("Close")
            cancel.isEnabled = true
            cancel.frame.origin.x = 450
            if !result.replaced.isEmpty {
                start.frame.origin.x = 20
                start.isHidden = false
                start.title = L("Show in Finder")
                start.action = #selector(reveal)
            }
        }
    }

    @objc private func reveal() {
        if let report { NSWorkspace.shared.activateFileViewerSelecting(report.replaced) }
    }
    @objc private func closeOrStop() {
        if let job { job.cancel(); cancel.isEnabled = false; return }
        if let sheet { sheet.sheetParent?.endSheet(sheet) }
    }
}
