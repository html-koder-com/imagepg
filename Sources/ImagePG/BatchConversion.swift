import AppKit
import Darwin

enum BatchConversion {
    struct Summary {
        var converted = 0
        var skipped: [(source: String, destination: String)] = []
        var failed: [String] = []
    }

    static func scan(_ folder: URL) throws -> [String: [URL]] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                options: .skipsHiddenFiles)
        var byFormat: [String: [URL]] = [:]
        for url in files {
            let ext = url.pathExtension.lowercased()
            guard ImageProcessing.canRead(ext), let info = try? url.resourceValues(forKeys: keys),
                  info.isRegularFile == true, info.isSymbolicLink != true else { continue }
            let format = ["jpeg": "jpg", "tif": "tiff"][ext] ?? ext
            byFormat[format, default: []].append(url)
        }
        return byFormat
    }

    static func convert(_ sources: [URL], to folder: URL, format: String, progress: (Int) -> Void) throws -> Summary {
        var summary = Summary()
        guard !sources.isEmpty else { return summary }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let workFolder = folder.appendingPathComponent(".ImagePG-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: workFolder, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: workFolder) }
        let temporary = workFolder.appendingPathComponent("image").appendingPathExtension(format)
        let keepTransparency = format != "jpg" && format != "bmp"

        let sorted = sources.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        for (index, source) in sorted.enumerated() {
            autoreleasepool {
                let name = source.lastPathComponent
                let destination = folder.appendingPathComponent(source.deletingPathExtension().lastPathComponent)
                    .appendingPathExtension(format)
                let collision = (source: name, destination: destination.lastPathComponent)
                if fileManager.fileExists(atPath: destination.path) {
                    summary.skipped.append(collision)
                    return
                }
                defer { try? fileManager.removeItem(at: temporary) }
                guard let image = ImageProcessing.fullImage(at: source),
                      ImageProcessing.save(image, to: temporary, type: format, quality: 0.9,
                                           transparency: keepTransparency, background: .white) else {
                    summary.failed.append(name)
                    return
                }
                // Publish a complete image without replacing a file created during encoding.
                let status = temporary.withUnsafeFileSystemRepresentation { from in
                    destination.withUnsafeFileSystemRepresentation { to in
                        guard let from, let to else { return EINVAL }
                        return renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
                    }
                }
                switch status {
                case 0: summary.converted += 1
                case EEXIST: summary.skipped.append(collision)
                default: summary.failed.append(name)
                }
            }
            progress(index + 1)
        }
        return summary
    }
}
