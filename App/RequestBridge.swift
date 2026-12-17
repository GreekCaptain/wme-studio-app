import Foundation
import WebKit

/// GM_xmlhttpRequest: Studio's requests to other sites (wme-studio.com, Google Sheets…), sent by the app. The
/// editor's cookies for the site go with them unless the request is anonymous, and cookies the site sets are kept
/// for the editor too, as a browser's userscript manager does.
final class RequestBridge {
    private let cookieStore: WKHTTPCookieStore
    private var tasks: [Int: URLSessionDataTask] = [:]
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 120
        return URLSession(configuration: configuration)
    }()

    init(cookieStore: WKHTTPCookieStore) {
        self.cookieStore = cookieStore
    }

    func abort(_ id: Int) {
        tasks.removeValue(forKey: id)?.cancel()
    }

    func send(_ body: [String: Any], reply: @escaping ([String: Any]) -> Void) {
        let id = (body["id"] as? NSNumber)?.intValue ?? 0
        guard let address = body["url"] as? String, let url = URL(string: address), url.scheme == "https" || url.scheme == "http" else {
            reply(["error": "Not a web address", "status": 0])
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = (body["method"] as? String) ?? "GET"
        for (name, value) in body["headers"] as? [String: Any] ?? [:] {
            request.setValue("\(value)", forHTTPHeaderField: name)
        }
        if let base64 = body["base64"] as? String {
            request.httpBody = Data(base64Encoded: base64)
        } else if let text = body["body"] as? String {
            request.httpBody = Data(text.utf8)
        }
        let anonymous = (body["anonymous"] as? Bool) ?? false
        let binary = (body["binary"] as? Bool) ?? false

        let start: () -> Void = { [weak self] in
            guard let self else { return }
            let task = self.session.dataTask(with: request) { data, response, error in
                DispatchQueue.main.async {
                    self.tasks.removeValue(forKey: id)
                    if let error = error as NSError? {
                        if error.code == NSURLErrorCancelled { return }
                        reply(["error": error.localizedDescription, "status": 0, "finalUrl": address])
                        return
                    }
                    let http = response as? HTTPURLResponse
                    let final = http?.url ?? url
                    var headers = ""
                    var plain: [String: String] = [:]
                    for (key, value) in http?.allHeaderFields ?? [:] {
                        headers += "\(key): \(value)\r\n"
                        plain["\(key)"] = "\(value)"
                    }
                    if !anonymous {
                        for cookie in HTTPCookie.cookies(withResponseHeaderFields: plain, for: final) {
                            self.cookieStore.setCookie(cookie)
                        }
                    }
                    var answer: [String: Any] = [
                        "status": http?.statusCode ?? 200,
                        "statusText": HTTPURLResponse.localizedString(forStatusCode: http?.statusCode ?? 200),
                        "headers": headers,
                        "finalUrl": final.absoluteString,
                        "type": http?.mimeType ?? ""
                    ]
                    let data = data ?? Data()
                    if binary { answer["base64"] = data.base64EncodedString() }
                    else { answer["text"] = Self.decode(data, encoding: http?.textEncodingName) }
                    reply(answer)
                }
            }
            self.tasks[id] = task
            task.resume()
        }

        if anonymous {
            start()
        } else {
            cookieStore.getAllCookies { cookies in
                let host = url.host?.lowercased() ?? ""
                let matching = cookies.filter { cookie in
                    let domain = cookie.domain.lowercased()
                    let bare = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
                    guard host == bare || host.hasSuffix("." + bare) else { return false }
                    if cookie.isSecure && url.scheme != "https" { return false }
                    return url.path.isEmpty || url.path.hasPrefix(cookie.path)
                }
                if !matching.isEmpty, request.value(forHTTPHeaderField: "Cookie") == nil {
                    for (name, value) in HTTPCookie.requestHeaderFields(with: matching) {
                        request.setValue(value, forHTTPHeaderField: name)
                    }
                }
                start()
            }
        }
    }

    private static func decode(_ data: Data, encoding name: String?) -> String {
        if let name {
            let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if cf != kCFStringEncodingInvalidId {
                let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
                if let text = String(data: data, encoding: encoding) { return text }
            }
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        return String(decoding: data, as: UTF8.self)
    }
}
