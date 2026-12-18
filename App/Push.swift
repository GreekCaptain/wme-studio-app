import UIKit
import UserNotifications

/// Notifications on this phone. Studio, in the editor, asks for them (Settings › Notifications); the app asks iOS,
/// gets the phone's token from Apple and hands it to Studio with a secret of its own, and Studio registers both with
/// wme-studio.com. The buttons on a notification come back here: Open and Reply open the editor on the request; Remind
/// me tomorrow and Mute this place today go straight to wme-studio.com with the secret.
final class PushManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = PushManager()
    /// Posted with the notification's data when someone taps it or one of its Open / Reply buttons.
    static let opened = Notification.Name("WMEStudioPushOpened")

    private static let site = URL(string: "https://wme-studio.com")!
    private var tokenWaiters: [(Result<String, Error>) -> Void] = []
    /// What was tapped before the editor was ready; the editor takes it once it is.
    private(set) var pending: [String: Any]?

    private var secret: String {
        if let saved = UserDefaults.standard.string(forKey: "wms.push.secret") { return saved }
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let made = bytes.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(made, forKey: "wms.push.secret")
        return made
    }
    private(set) var token: String? {
        get { UserDefaults.standard.string(forKey: "wms.push.token") }
        set { UserDefaults.standard.set(newValue, forKey: "wms.push.token") }
    }
    /// TestFlight and App Store builds talk to Apple's production server; a build run from Xcode to the sandbox.
    private var apnsEnvironment: String {
        #if DEBUG
        return "sandbox"
        #else
        return "production"
        #endif
    }

    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let open = UNNotificationAction(identifier: "open", title: "Open in WME", options: [.foreground])
        let reply = UNTextInputNotificationAction(identifier: "reply", title: "Reply", options: [.foreground], textInputButtonTitle: "Open in WME", textInputPlaceholder: "Your reply, sent from WME")
        let remind = UNNotificationAction(identifier: "remind", title: "Remind me tomorrow", options: [])
        let mute = UNNotificationAction(identifier: "mute", title: "Mute this place today", options: [.destructive])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "WMS_REQUEST", actions: [open, reply, remind, mute], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "WMS_SUMMARY", actions: [open], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "WMS_TEST", actions: [], intentIdentifiers: [], options: [])
        ])
        // Already allowed: keep the token fresh (Apple can change it).
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
            DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() }
        }
    }

    // MARK: Asked from Studio

    /// Where things stand, for Studio's settings page.
    func status(_ done: @escaping ([String: Any]) -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let state: String
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: state = "on"
            case .denied: state = "denied"
            default: state = "unasked"
            }
            var answer: [String: Any] = ["state": state, "env": self.apnsEnvironment, "tz": TimeZone.current.identifier]
            if state == "on", let token = self.token { answer["token"] = token; answer["secret"] = self.secret }
            DispatchQueue.main.async { done(answer) }
        }
    }

    /// Asks iOS (the first time), then Apple for the phone's token.
    func enable(_ done: @escaping ([String: Any]) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            DispatchQueue.main.async {
                guard granted else {
                    done(["ok": false, "state": "denied", "error": error?.localizedDescription ?? "Notifications are off for WME Studio in the iPhone’s Settings."])
                    return
                }
                self.tokenWaiters.append { result in
                    switch result {
                    case .success(let token):
                        done(["ok": true, "state": "on", "token": token, "secret": self.secret, "env": self.apnsEnvironment, "tz": TimeZone.current.identifier])
                    case .failure(let error):
                        done(["ok": false, "state": "on", "error": error.localizedDescription])
                    }
                }
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }

    /// The iPhone's own settings for the app, where notifications can be turned back on.
    func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    // MARK: From the app delegate

    func gotToken(_ data: Data) {
        let text = data.map { String(format: "%02x", $0) }.joined()
        token = text
        let waiters = tokenWaiters; tokenWaiters = []
        waiters.forEach { $0(.success(text)) }
    }

    func tokenFailed(_ error: Error) {
        let waiters = tokenWaiters; tokenWaiters = []
        waiters.forEach { $0(.failure(error)) }
    }

    func takePending() -> [String: Any]? {
        defer { pending = nil }
        return pending
    }

    // MARK: UNUserNotificationCenterDelegate

    /// Shown as a banner even while the editor is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        var data = content.userInfo["wms"] as? [String: Any] ?? [:]
        switch response.actionIdentifier {
        case "remind", "mute":
            action(response.actionIdentifier, data: data, title: content.title, body: content.body, done: completionHandler)
            return
        case "reply":
            if let text = (response as? UNTextInputNotificationResponse)?.userText, !text.isEmpty { data["reply"] = text }
        default:
            break
        }
        pending = data
        NotificationCenter.default.post(name: Self.opened, object: nil, userInfo: data)
        completionHandler()
    }

    /// Remind me tomorrow / Mute this place today, without opening the app.
    private func action(_ name: String, data: [String: Any], title: String, body: String, done: @escaping () -> Void) {
        guard let token else { done(); return }
        var request = URLRequest(url: Self.site.appendingPathComponent("api/push/action"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var payload: [String: Any] = ["token": token, "secret": secret, "action": name, "data": data, "title": title, "body": body]
        if name == "mute" { payload["mute"] = data["mute"] as? String ?? "" }
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        URLSession.shared.dataTask(with: request) { _, _, _ in done() }.resume()
    }
}
