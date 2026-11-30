import AppKit
import ImageIO
import UniformTypeIdentifiers

@main
struct BatchConversionCheck {
    static func main() throws {
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory.appendingPathComponent("ImagePG-batch-check-\(UUID().uuidString)")
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: folder) }
        let context = ImageProcessing.context(width: 64, height: 48)!
        context.setFillColor(NSColor.systemBlue.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        let image = context.makeImage()!
        func fixture(_ name: String, format: String) -> URL {
            let url = folder.appendingPathComponent(name)
            precondition(ImageProcessing.save(image, to: url, type: format, quality: 0.9, transparency: false, background: .white))
            return url
        }
        let heic = fixture("Picture.HEIC", format: "heic")
        let png = fixture("Diagram.png", format: "png")
        _ = fixture("Duplicate.heic", format: "heic")
        _ = fixture("Duplicate.png", format: "png")
        _ = fixture("Existing.JPEG", format: "jpeg")
        _ = fixture("Unselected.tif", format: "tif")
        try Data("bad image".utf8).write(to: folder.appendingPathComponent("Broken.heic"))
        try fileManager.createDirectory(at: folder.appendingPathComponent("Folder.png"), withIntermediateDirectories: false)
        try fileManager.createSymbolicLink(at: folder.appendingPathComponent("Link.png"), withDestinationURL: png)
        let original = try Data(contentsOf: heic)
        let output = folder.appendingPathComponent(L("Converted Images Folder"), isDirectory: true)
        try fileManager.createDirectory(at: output, withIntermediateDirectories: false)
        let collision = output.appendingPathComponent("Diagram.jpg")
        let existing = Data("existing output".utf8)
        try existing.write(to: collision)

        let app = NSApplication.shared
        let delegate = ImagePGAppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        let window = app.windows.first { $0 is ImagePGWindow }!
        let toolbar = window.toolbar!
        let item = toolbar.items.first { $0.itemIdentifier.rawValue == "batchConvert" }!
        let action = item.action!
        let fileMenu = app.mainMenu!.items.first { $0.title == L("File") }!.submenu!
        let menuItem = fileMenu.items.first { $0.action == action }!
        precondition(window.subtitle == L("No image") && item.isEnabled && item.image != nil)
        precondition(delegate.validateMenuItem(menuItem))

        precondition(app.sendAction(action, to: menuItem.target, from: menuItem))
        let menuSheet = window.attachedSheet!
        button(titled: L("Cancel"), in: menuSheet).performClick(nil)
        wait { window.attachedSheet == nil && item.isEnabled }

        precondition(app.sendAction(action, to: item.target, from: item))
        let sheet = window.attachedSheet!
        let controller = sheet.windowController as! BatchConversionWindow
        precondition(!button(titled: L("Convert"), in: sheet).isEnabled)
        controller.loadSource(folder)
        wait { views(in: sheet.contentView!).contains { ($0 as? NSButton)?.title == "HEIC" } }
        let target = views(in: sheet.contentView!).compactMap { $0 as? NSPopUpButton }.first!
        precondition(!target.itemTitles.contains("JPEG") && !button(titled: "JPG", in: sheet).isEnabled)
        target.selectItem(withTitle: "PNG")
        precondition(app.sendAction(target.action!, to: target.target, from: target))
        precondition(!button(titled: "PNG", in: sheet).isEnabled && button(titled: "JPG", in: sheet).isEnabled)
        target.selectItem(withTitle: "JPG")
        precondition(app.sendAction(target.action!, to: target.target, from: target))
        button(titled: "HEIC", in: sheet).performClick(nil)
        button(titled: "PNG", in: sheet).performClick(nil)
        button(titled: L("Convert files (%d)", 5), in: sheet).performClick(nil)
        wait { views(in: sheet.contentView!).contains { ($0 as? NSButton)?.title == L("Close") } }

        let converted = output.appendingPathComponent("Picture.jpg")
        let encoded = CGImageSourceCreateWithURL(converted as CFURL, nil)!
        precondition(CGImageSourceGetType(encoded) as String? == UTType.jpeg.identifier)
        precondition(ImageProcessing.dimensions(at: converted) == CGSize(width: 64, height: 48))
        let afterCollision = try Data(contentsOf: collision)
        let afterOriginal = try Data(contentsOf: heic)
        precondition(afterCollision == existing && afterOriginal == original)
        let files = try fileManager.contentsOfDirectory(atPath: output.path)
        precondition(Set(files) == ["Picture.jpg", "Diagram.jpg", "Duplicate.jpg"])
        let report = views(in: sheet.contentView!).compactMap { ($0 as? NSTextView)?.string }.first!
        precondition(report.contains(L("%@ → %@", "Diagram.png", "Diagram.jpg")))
        precondition(report.contains(L("%@ → %@", "Duplicate.png", "Duplicate.jpg")))
        precondition(report.contains("Broken.heic"))
        button(titled: L("Close"), in: sheet).performClick(nil)
        wait { window.attachedSheet == nil && item.isEnabled }
        print("OK: batch menu and toolbar in the empty viewer, multiple types, HEIC to JPEG, collisions and failed images")
    }

    private static func views(in view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(views(in:))
    }

    private static func button(titled title: String, in window: NSWindow) -> NSButton {
        views(in: window.contentView!).compactMap { $0 as? NSButton }.first { $0.title == title }!
    }

    private static func wait(file: StaticString = #file, line: UInt = #line, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(10)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        precondition(condition(), "The batch sheet did not reach the expected state", file: file, line: line)
    }
}
