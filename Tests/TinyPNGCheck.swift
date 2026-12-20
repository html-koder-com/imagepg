import Foundation
import AppKit

@main
struct TinyPNGCheck {
    static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ImagePG-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let other = root.appendingPathComponent("other")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        let first = root.appendingPathComponent("Snímek.PNG")
        let second = other.appendingPathComponent("Snímek.PNG")
        let broken = root.appendingPathComponent("bad.jpg")
        let link = root.appendingPathComponent("link.png")
        let canvas = ImageProcessing.context(width: 20, height: 20)!
        canvas.setFillColor(NSColor.systemRed.cgColor)
        canvas.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        let image = canvas.makeImage()!
        precondition(ImageProcessing.save(image, to: first, type: "png", quality: 1, transparency: false, background: .white))
        let compressed = try Data(contentsOf: first)
        // The extra bytes make the local fixture larger than the simulated result.
        try (compressed + Data(repeating: 0, count: 100)).write(to: first)
        try fm.copyItem(at: first, to: second)
        try fm.createSymbolicLink(at: link, withDestinationURL: first)
        try Data("invalid".utf8).write(to: broken)
        let original = try Data(contentsOf: first)
        var selection = TinyPNG.Selection()
        selection.add([first, second, first, link, root, URL(string: "https://example.org/a.png")!])
        selection.add([broken])
        precondition(selection.files == [first, second, broken] && selection.ignored == 3)
        let location = "https://api.tinify.com/output/abc"
        func response(_ request: URLRequest, _ status: Int, _ url: String? = nil) -> HTTPURLResponse {
            HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                            headerFields: url.map { ["Location": $0] })!
        }
        var uploads = 0
        let service: TinyPNG.Send = { request in
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Basic " + Data("api:test".utf8).base64EncodedString())
            if request.httpMethod == "POST" {
                precondition(request.url?.absoluteString == "https://api.tinify.com/shrink" && request.httpBody == original)
                uploads += 1
                return (Data(), response(request, 201, location))
            }
            precondition(request.httpMethod == "GET" && request.url?.absoluteString == location)
            return (compressed, response(request, 200))
        }
        var steps = [Int]()
        let report = await TinyPNG.run(selection.files, key: "test", transport: service) { i, _ in steps.append(i) }
        precondition(steps == [0, 1, 2] && report.completed == 2 && report.failed == 1 && uploads == 2)
        for file in [first, second] {
            let bytes = try Data(contentsOf: file)
            precondition(bytes == compressed)
        }
        let count = try fm.contentsOfDirectory(atPath: root.path).count
        precondition(count == 4 && report.saved == 200)
        let same = await TinyPNG.run([first], key: "test", transport: { req in
            (original, response(req, 200, location))
        }) { _, _ in }
        let untouched = try Data(contentsOf: first)
        precondition(same.completed == 0 && same.failed == 0 && untouched == compressed)
        try original.write(to: second)
        let race = await TinyPNG.run([second], key: "test", transport: { req in
            if req.httpMethod == "GET" { try Data("edited".utf8).write(to: second) }
            return (compressed, response(req, 200, location))
        }) { _, _ in }
        let edited = try Data(contentsOf: second)
        precondition(race.completed == 0 && edited == Data("edited".utf8))
        for code in [401, 429] {
            var calls = 0
            let stopped = await TinyPNG.run([first, second], key: "test", transport: { req in
                calls += 1
                return (Data(), response(req, code))
            }) { _, _ in }
            precondition(calls == 1 && stopped.stopped != nil && stopped.completed == 0)
        }
        for badURL in ["http://api.tinify.com/output/id", "https://api.tinify.com.evil.example/output/id",
                       "https://api.tinify.com/shrink", "https://api.tinify.com:8080/output/id"] {
            do {
                _ = try await TinyPNG.compress(original, key: "test") { req in
                    precondition(req.httpMethod == "POST")
                    return (Data(), response(req, 201, badURL))
                }
                fatalError("Invalid URL accepted")
            } catch TinyPNG.Failure.response {}
        }
        let invalid = await TinyPNG.run([first], key: "test", transport: { req in
            (Data("<html>".utf8), response(req, 200, location))
        }) { _, _ in }
        precondition(invalid.completed == 0 && invalid.failed == 1)
        let canceled = await TinyPNG.run([first, second], key: "test", transport: { _ in
            throw CancellationError()
        }) { _, _ in }
        precondition(canceled.completed == 0 && canceled.failed == 0 && canceled.stopped != nil)
        let unchanged = try Data(contentsOf: first)
        precondition(unchanged == compressed)
        print("OK: multi-file selection, HTTP, invalid inputs, collisions, cancellation, limits and redirects")
    }
}
