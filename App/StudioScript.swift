import Foundation

/// Studio's saved values (its settings, layouts…), as JSON text by name. What GM_setValue writes on the page lands
/// here, and each page start gets all of them back.
final class ValueStore {
    private static let key = "studioValues"
    private(set) var values: [String: String]

    init() {
        values = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    func set(_ key: String, _ value: String) {
        values[key] = value
        persist()
    }

    func delete(_ key: String) {
        values.removeValue(forKey: key)
        persist()
    }

    private var pending = false
    private func persist() {
        // Many writes come together (a settings change saves several values): written once they've settled.
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            self.pending = false
            UserDefaults.standard.set(self.values, forKey: Self.key)
        }
    }

    func flush() {
        pending = false
        UserDefaults.standard.set(values, forKey: Self.key)
    }
}

/// The one script the app puts on the editor's page: the manager features (gm-shim.js), then Studio's libraries and
/// its main file, all in one function, as a userscript manager runs them.
enum StudioScript {
    private static let shim: String = {
        guard let url = Bundle.main.url(forResource: "gm-shim", withExtension: "js", subdirectory: "Web"), let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }()

    /// The part that is the same on every page start (Studio's own code), built once per Studio download.
    static func code(for bundle: StudioBundle) -> String {
        var parts = bundle.requires
        parts.append(bundle.main)
        return parts.joined(separator: "\n;\n")
    }

    static func source(bundle: StudioBundle, code: String, values: [String: String], appVersion: String) -> String {
        let info: [String: Any] = [
            "script": [
                "name": bundle.name,
                "version": bundle.version,
                "namespace": "https://www.waze.com/editor",
                "resources": bundle.resources.keys.sorted().map { ["name": $0] }
            ],
            "scriptHandler": "WME Studio App",
            "version": appVersion,
            "platform": ["os": "ios"],
            "scriptSource": bundle.main
        ]
        let prelude = shim
            .replacingOccurrences(of: "/*__WS_STORE__*/{}", with: json(values))
            .replacingOccurrences(of: "/*__WS_INFO__*/{}", with: json(info))
            .replacingOccurrences(of: "/*__WS_RESOURCES__*/{}", with: json(bundle.resources))
            .replacingOccurrences(of: "/*__WS_MATCHES__*/[]", with: json(bundle.matches))
        return "(function () {\n" + prelude + "\n;\n" + code + "\n})();\n//# sourceURL=wme-studio-app.js\n"
    }

    private static func json(_ value: Any) -> String {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]) else { return "null" }
        // U+2028/U+2029 are fine in JSON but end a line in older JavaScript.
        return String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}
