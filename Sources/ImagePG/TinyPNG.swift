import Foundation
import ImageIO

// Reject redirects on both requests. Only api.tinify.com may receive the key and image.
private final class TinyPNGRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum TinyPNG {
    static let extensions = ["png", "jpg", "jpeg", "webp", "avif"]

    static func accepts(_ file: URL) -> Bool {
        file.isFileURL && extensions.contains(file.pathExtension.lowercased())
    }

    struct Selection {
        private(set) var files = [URL]()
        private var paths = Set<String>()
        private(set) var ignored = 0

        mutating func add(_ candidates: [URL]) {
            for file in candidates {
                guard accepts(file), !file.hasDirectoryPath,
                      let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                      info.isRegularFile == true, info.isSymbolicLink != true else { ignored += 1; continue }
                if paths.insert(file.standardizedFileURL.path).inserted { files.append(file) }
            }
        }
    }

    enum Failure: LocalizedError, Equatable {
        case key, limit, invalid, response, http(Int)
        var errorDescription: String? {
            switch self {
            case .key: return L("Check your TinyPNG API key.")
            case .limit: return L("TinyPNG limit reached. Try again later or check your plan.")
            case .invalid: return L("Invalid or unsupported image.")
            case .response: return L("Invalid response from TinyPNG.")
            case .http(let code): return L("TinyPNG error (HTTP %d).", code)
            }
        }
    }

    typealias Send = (URLRequest) async throws -> (Data, URLResponse)

    static func compress(_ data: Data, key: String, send: Send) async throws -> Data {
        guard !key.isEmpty else { throw Failure.key }
        let auth = "Basic " + Data("api:\(key)".utf8).base64EncodedString()
        func request(_ url: URL, body: Data? = nil) async throws -> (Data, HTTPURLResponse) {
            try Task.checkCancellation()
            var req = URLRequest(url: url, timeoutInterval: 90)
            req.setValue(auth, forHTTPHeaderField: "Authorization")
            if let body {
                req.httpMethod = "POST"
                req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                req.httpBody = body
            }
            let (bytes, raw) = try await send(req)
            guard let response = raw as? HTTPURLResponse else { throw Failure.response }
            switch response.statusCode {
            case 401, 403: throw Failure.key
            case 429: throw Failure.limit
            case 400, 415: throw Failure.invalid
            case 200...299: return (bytes, response)
            default: throw Failure.http(response.statusCode)
            }
        }
        let (_, response) = try await request(URL(string: "https://api.tinify.com/shrink")!, body: data)
        guard let location = response.value(forHTTPHeaderField: "Location"),
              let url = URL(string: location), url.scheme == "https", url.host == "api.tinify.com",
              url.user == nil, url.password == nil, url.port == nil,
              url.path.hasPrefix("/output/") else { throw Failure.response }
        return try await request(url).0
    }

    struct Report {
        var replaced = [URL]()
        var completed: Int { replaced.count }
        var failed = 0
        var verifiedKey = false
        var saved: Int64 = 0
        var lines = [String]()
        var stopped: String?
    }

    private static func dimensions(_ bytes: Data, extension ext: String) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete, CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source) as String?,
              type == ImageProcessing.type(for: ext)?.identifier,
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }
        return CGSize(width: image.width, height: image.height)
    }

    static func run(_ files: [URL], key: String, transport: Send? = nil,
                    progress: @MainActor (Int, String) -> Void) async -> Report {
        var report = Report()
        guard !files.isEmpty else { return report }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: TinyPNGRedirectPolicy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let send: Send = transport ?? { try await session.data(for: $0) }
        for (index, file) in files.enumerated() {
            let name = file.lastPathComponent
            await progress(index, name)
            do {
                try Task.checkCancellation()
                let ext = file.pathExtension.lowercased()
                guard accepts(file), (try file.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink == false else {
                    throw Failure.invalid
                }
                guard FileManager.default.isWritableFile(atPath: file.path) else { throw CocoaError(.fileWriteNoPermission) }
                let input = try Data(contentsOf: file)
                guard let size = dimensions(input, extension: ext) else { throw Failure.invalid }
                let output = try await compress(input, key: key, send: send)
                try Task.checkCancellation()
                guard dimensions(output, extension: ext) == size else { throw Failure.response }
                report.verifiedKey = true
                guard output.count < input.count else {
                    report.lines.append(name + " — " + L("No size reduction"))
                    continue
                }
                // Do not overwrite another editor’s changes made during the request.
                let current = URL(fileURLWithPath: file.path)
                guard (try current.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink == false,
                      try Data(contentsOf: current) == input else {
                    report.lines.append(name + " — " + L("File changed during optimization"))
                    continue
                }
                try Task.checkCancellation()
                try output.write(to: current, options: .atomic)
                report.replaced.append(file)
                report.saved += Int64(input.count - output.count)
                let sizes = [input.count, output.count].map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
                report.lines.append(name + " — " + L("%@ → %@", sizes[0], sizes[1]))
            } catch {
                if Task.isCancelled || error is CancellationError {
                    report.stopped = L("Optimization canceled.")
                    break
                }
                report.failed += 1
                report.lines.append(name + " — " + error.localizedDescription)
                if let failure = error as? Failure, failure == .key || failure == .limit {
                    report.stopped = failure.localizedDescription
                    break
                }
                if error is URLError { report.stopped = error.localizedDescription; break }
            }
        }
        return report
    }
}
