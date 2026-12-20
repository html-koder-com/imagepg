import AppKit

@main
struct TinyPNGWindowCheck {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = ImagePGAppDelegate()
        app.delegate = delegate
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        let parent = app.windows.first { $0 is ImagePGWindow }!
        let toolbar = parent.toolbar!
        let optimize = toolbar.items.first { $0.itemIdentifier.rawValue == "optimizeImages" }!
        let fileMenu = app.mainMenu!.items.first { $0.title == L("File") }!.submenu!
        let menu = fileMenu.items.first { $0.title == L("Optimize with TinyPNG…") }!
        precondition(optimize.action == menu.action && optimize.target === delegate)
        precondition(optimize.isEnabled && optimize.image != nil && optimize.toolTip == menu.title)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ImagePG-UI-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let files = ["one.png", "two.JPEG", "three.webp"].map { root.appendingPathComponent($0) }
        for file in files { try Data().write(to: file) }
        let settings = root.appendingPathComponent("Settings")
        try Data(#"{"api":" example-test-token "}"#.utf8).write(to: settings)
        let imported = try TinyPNGKey.imported(from: settings)
        precondition(imported == "example-test-token")
        try Data(#"{"other":"bad"}"#.utf8).write(to: settings)
        precondition((try? TinyPNGKey.imported(from: settings)) == nil)
        let flow = TinyPNGFlow()
        flow.begin(files, window: parent, protectedFile: nil, readKey: { imported }) { _ in }
        let sheet = flow.sheet!
        let view = sheet.contentView!
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        let buttons = views(view).compactMap { $0 as? NSButton }
        let start = buttons.first { $0.title == L("Optimize (%d)", 3) }!
        precondition(start.isEnabled)
        flow.add([files[0]])
        precondition(start.title == L("Optimize (%d)", 3))
        let drop = views(view).compactMap { $0 as? TinyPNGDropArea }.first!
        precondition(views(drop).compactMap { $0 as? NSTextField }.contains { $0.stringValue == L("Drop images here") })
        precondition(views(drop).compactMap { $0 as? NSButton }.contains { $0.title == L("Choose files…") })
        for button in buttons where !button.title.isEmpty {
            if button.intrinsicContentSize.width > button.frame.width + 2 { print("Check width", button.title) }
        }
        if let path = ProcessInfo.processInfo.environment["IMAGEPG_TEST_SNAPSHOT"] {
            view.layoutSubtreeIfNeeded()
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
        }
        buttons.first { $0.title == L("Clear selection") }!.performClick(nil)
        precondition(!start.isEnabled)
        drop.receive?(files)
        precondition(start.isEnabled && start.title == L("Optimize (%d)", 3))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        if board.writeObjects(files as [NSURL]) {
            precondition(ImageCanvasView.droppedFiles(board).map(\.path) == files.map(\.path))
        } else { print("Pasteboard unavailable") }
        print("OK: optimization toolbar item, key import, multi-file sheet, duplicate suppression, clear and drop")
    }
}
