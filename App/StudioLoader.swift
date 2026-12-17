import Foundation

/// WME Studio as the app runs it: its main file, the libraries its header asks for (@require), the data files
/// (@resource) and the pages it runs on (@match). Kept on the phone, so the editor opens at once; a newer Studio is
/// fetched in the background and used from the next start.
struct StudioBundle: Codable {
    var address: String
    var main: String
    var requires: [String]
    var resources: [String: String]
    var version: String
    var name: String
    var matches: [String]
    var fetchedAt: Date
}

enum StudioLoaderError: LocalizedError {
    case badAddress
    case notAScript
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .badAddress: return "That isn’t a web address."
        case .notAScript: return "The address doesn’t give a WME Studio file."
        case let .http(code, address): return "The server answered \(code) for \(address)."
        }
    }
}

final class StudioLoader {
    /// Where WME Studio comes from when the app has none of its own and no address was given.
    static let releaseAddress = "https://wme-studio.com/studio/WME-Studio.user.js"
    private static let addressKey = "studioFileAddress"

    /// A Studio file address the tester gave (app menu › Studio file address), used in place of the Studio built
    /// into the app; nil for the built-in one.
    var customAddress: String? {
        get { UserDefaults.standard.string(forKey: Self.addressKey) }
        set {
            let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty { UserDefaults.standard.removeObject(forKey: Self.addressKey) }
            else { UserDefaults.standard.set(trimmed, forKey: Self.addressKey) }
        }
    }

    /// The address Studio is downloaded from.
    var address: String { customAddress ?? Self.releaseAddress }

    /// The Studio that came with the app (put in while it was built, see ci/fetch-studio.py), if it has one.
    static func builtIn() -> StudioBundle? {
        guard let folder = Bundle.main.url(forResource: "Studio", withExtension: nil, subdirectory: "Web"),
              let data = try? Data(contentsOf: folder.appendingPathComponent("studio.json")),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let mainName = manifest["main"] as? String,
              let main = try? String(contentsOf: folder.appendingPathComponent(mainName), encoding: .utf8) else { return nil }
        let read = { (name: String) in (try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)) ?? "" }
        let requires = (manifest["requires"] as? [String] ?? []).map(read)
        var resources: [String: String] = [:]
        for (label, name) in manifest["resources"] as? [String: String] ?? [:] { resources[label] = read(name) }
        let matches = manifest["matches"] as? [String] ?? []
        return StudioBundle(
            address: "built-in",
            main: main,
            requires: requires,
            resources: resources,
            version: manifest["version"] as? String ?? "",
            name: manifest["name"] as? String ?? "WME Studio",
            matches: matches.isEmpty ? ["https://www.waze.com/*editor*", "https://beta.waze.com/*editor*"] : matches,
            fetchedAt: Date()
        )
    }

    private let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Studio", isDirectory: true)
    }()
    private var cacheFile: URL { folder.appendingPathComponent("studio.json") }

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 60
        return URLSession(configuration: configuration)
    }()

    func cached() -> StudioBundle? {
        guard let data = try? Data(contentsOf: cacheFile) else { return nil }
        return try? JSONDecoder().decode(StudioBundle.self, from: data)
    }

    func forget() {
        try? FileManager.default.removeItem(at: cacheFile)
    }

    private func save(_ bundle: StudioBundle) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(bundle).write(to: cacheFile, options: .atomic)
    }

    /// Downloads Studio from `address` with everything its header names, and keeps it.
    func fetch() async throws -> StudioBundle {
        let address = self.address
        guard let url = URL(string: address), url.scheme == "https" || url.scheme == "http" else { throw StudioLoaderError.badAddress }
        let main = try await text(url)
        let header = Self.header(of: main)
        guard !header.isEmpty else { throw StudioLoaderError.notAScript }

        var requires: [String] = []
        for line in header where line.key == "require" {
            guard let link = URL(string: line.value, relativeTo: url)?.absoluteURL else { continue }
            requires.append(try await text(link))
        }
        var resources: [String: String] = [:]
        for line in header where line.key == "resource" {
            let parts = line.value.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count == 2, let link = URL(string: parts[1].trimmingCharacters(in: .whitespaces), relativeTo: url)?.absoluteURL else { continue }
            resources[parts[0]] = try await text(link)
        }
        let matches = header.filter { $0.key == "match" || $0.key == "include" }.map(\.value)
        let bundle = StudioBundle(
            address: address,
            main: main,
            requires: requires,
            resources: resources,
            version: header.first { $0.key == "version" }?.value ?? "",
            name: header.first { $0.key == "name" }?.value ?? "WME Studio",
            matches: matches.isEmpty ? ["https://www.waze.com/*editor*", "https://beta.waze.com/*editor*"] : matches,
            fetchedAt: Date()
        )
        try save(bundle)
        return bundle
    }

    private func text(_ url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.setValue("WME Studio for iOS", forHTTPHeaderField: "X-WME-Studio-App")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw StudioLoaderError.http(http.statusCode, url.absoluteString)
        }
        return String(decoding: data, as: UTF8.self)
    }

    struct HeaderLine { let key: String; let value: String }

    /// The lines between `// ==UserScript==` and `// ==/UserScript==`.
    static func header(of source: String) -> [HeaderLine] {
        guard let start = source.range(of: "==UserScript=="), let end = source.range(of: "==/UserScript==", range: start.upperBound..<source.endIndex) else { return [] }
        var lines: [HeaderLine] = []
        for raw in source[start.upperBound..<end.lowerBound].split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("//") else { continue }
            line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("@") else { continue }
            let body = line.dropFirst()
            guard let space = body.firstIndex(where: { $0 == " " || $0 == "\t" }) else { continue }
            lines.append(HeaderLine(key: String(body[..<space]), value: body[space...].trimmingCharacters(in: .whitespaces)))
        }
        return lines
    }
}
