import SafariServices
import UIKit
import WebKit

/// The Waze Map Editor, full screen, with WME Studio in it.
final class EditorViewController: UIViewController {
    private static let editorAddress = URL(string: "https://www.waze.com/editor")!

    private var webView: WKWebView!
    private let loader = StudioLoader()
    private let store = ValueStore()
    private var requests: RequestBridge!
    private var bundle: StudioBundle?
    private var studioCode = ""
    private var studioOff = false
    private var menuItems: [(id: Int, name: String)] = []
    private let cover = LoadingCover()
    private var notice: UIButton?
    private var pendingBundle: StudioBundle?
    private var signInView: SignInView?
    /// The tester chose Waze's own sign-in page: the app's stays away until the editor has opened.
    private var preferWebSignIn = false
    private var signInTimer: Timer?
    /// Looks every moment for Waze's sign-in box, which the editor shows inside its own page.
    private var signInWatch: Timer?
    /// Waze's sign-in is on screen, as its own page or as the box inside the editor.
    private var onSignIn = false
    /// Looks, while the opening screen is up, whether the map and Studio are ready to be shown.
    private var readyWatch: Timer?
    private var readyDeadline = Date()

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "1.0") (\(info?["CFBundleVersion"] as? String ?? "1"))"
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(named: "LaunchBackground")

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        // "Continue with Google" presses the page's Google button for you, which opens Google's window.
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        // Look like Safari on this iPhone: the editor turns some browsers away.
        let major = UIDevice.current.systemVersion.split(separator: ".").first.map(String.init) ?? "18"
        configuration.applicationNameForUserAgent = "Version/\(major).0 Mobile/15E148 Safari/604.1"
        let controller = configuration.userContentController
        for name in ["wsstore", "wsclip", "wsopen", "wsmenu", "wsapp", "wsxhrAbort"] {
            controller.add(ScriptHandler(self), contentWorld: .page, name: name)
        }
        controller.addScriptMessageHandler(ScriptHandler(self), contentWorld: .page, name: "wsxhr")
        // What Studio asks the phone itself: notifications and the camera (5.1.0).
        controller.addScriptMessageHandler(ScriptHandler(self), contentWorld: .page, name: "wsnative")

        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = view.backgroundColor
        webView.scrollView.backgroundColor = view.backgroundColor
        webView.scrollView.bounces = false
        // The web view sits inside the safe area itself; letting it add the notch's inset too pushed the editor
        // sideways in landscape, so its right and bottom ran off the screen.
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.allowsBackForwardNavigationGestures = false
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            // Clear of the notch and the rounded corners when the phone is turned sideways.
            webView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor)
        ])
        requests = RequestBridge(cookieStore: configuration.websiteDataStore.httpCookieStore)

        cover.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(cover)
        NSLayoutConstraint.activate([
            cover.topAnchor.constraint(equalTo: view.topAnchor),
            cover.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            cover.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        let press = UILongPressGestureRecognizer(target: self, action: #selector(threeFingerPress(_:)))
        press.numberOfTouchesRequired = 3
        press.minimumPressDuration = 0.6
        press.cancelsTouchesInView = false
        view.addGestureRecognizer(press)
        NotificationCenter.default.addObserver(self, selector: #selector(shaken), name: ShakeWindow.shaken, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(notificationOpened), name: PushManager.opened, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(goingAway), name: UIApplication.willResignActiveNotification, object: nil)

        signInWatch = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.syncSignIn() }

        start()
    }

    // MARK: Starting

    private func start() {
        // The Studio that came with the app, unless a Studio file address was given.
        if loader.customAddress == nil, let builtIn = StudioLoader.builtIn() {
            use(builtIn)
            openEditor()
            return
        }
        if let cached = loader.cached(), cached.address == loader.address {
            use(cached)
            openEditor()
            refreshInBackground()
        } else {
            cover.show(text: "Getting WME Studio")
            Task { await firstDownload() }
        }
    }

    private func firstDownload() async {
        do {
            let fresh = try await loader.fetch()
            use(fresh)
            openEditor()
        } catch {
            cover.hide()
            let alert = UIAlertController(title: "WME Studio couldn’t be downloaded", message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Try again", style: .default) { [weak self] _ in
                self?.cover.show(text: "Getting WME Studio")
                Task { await self?.firstDownload() }
            })
            alert.addAction(UIAlertAction(title: "Studio file address…", style: .default) { [weak self] _ in self?.askForAddress() })
            alert.addAction(UIAlertAction(title: "Open the editor without Studio", style: .cancel) { [weak self] _ in
                self?.studioOff = true
                self?.openEditor()
            })
            present(alert, animated: true)
        }
    }

    private func refreshInBackground() {
        Task {
            guard let fresh = try? await loader.fetch() else { return }
            guard fresh.main != bundle?.main || fresh.requires != bundle?.requires else { return }
            pendingBundle = fresh
            showNotice("WME Studio \(fresh.version) is ready · Tap to reload")
        }
    }

    private func use(_ newBundle: StudioBundle) {
        bundle = newBundle
        studioCode = StudioScript.code(for: newBundle)
        studioOff = false
        // "5.0.0-beta.557" shows as "5.0" under the logo.
        cover.versionText = newBundle.version.split(separator: ".").prefix(2).map(String.init).joined(separator: ".")
        installScript()
    }

    /// Puts Studio on the next page that starts, with the values saved so far.
    private func installScript() {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        guard !studioOff, let bundle else { return }
        let source = StudioScript.source(bundle: bundle, code: studioCode, values: store.values, appVersion: appVersion)
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
    }

    private func openEditor() {
        cover.show(text: "Opening the editor")
        webView.load(URLRequest(url: Self.editorAddress))
    }

    private func reloadEditor() {
        if let pending = pendingBundle { use(pending); pendingBundle = nil }
        notice?.removeFromSuperview(); notice = nil
        installScript()
        if webView.url == nil { openEditor() } else { webView.reload() }
    }

    @objc private func goingAway() { store.flush() }

    // MARK: The app's menu (shake the phone, or press with three fingers)

    @objc private func shaken() { showMenu() }

    @objc private func threeFingerPress(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began { showMenu() }
    }

    /// What the page and Studio see on this phone, copied for a bug report: the screen, touch, Studio's own marks on
    /// the page and its saved phone settings. No account details.
    private func copyDetails() {
        let script = """
        (() => {
          const html = document.documentElement, marks = {};
          for (const attribute of html.attributes) if (/^data-(wme-studio|ws)/.test(attribute.name)) marks[attribute.name] = attribute.value.slice(0, 60);
          const media = query => { try { return matchMedia(query).matches; } catch (_) { return null; } };
          return JSON.stringify({
            page: location.pathname, app: window.WMEStudioApp ? { platform: window.WMEStudioApp.platform, version: window.WMEStudioApp.version } : null,
            touchPoints: navigator.maxTouchPoints, coarse: media('(pointer: coarse)'), fine: media('(pointer: fine)'), hoverNone: media('(hover: none)'),
            screen: [screen.width, screen.height], window: [innerWidth, innerHeight], dpr: devicePixelRatio, orientation: (screen.orientation && screen.orientation.type) || String(window.orientation),
            topFrame: window.top === window.self, viewport: (document.querySelector('meta[name=viewport]') || {}).content || null,
            studioOn: !!document.getElementById('wme-studio-userscript-ui'), marks, online: navigator.onLine,
            problems: (() => { try { return (window.WMEStudioRecentProblems || []).slice(-8); } catch (_) { return null; } })()
          });
        })()
        """
        webView.evaluateJavaScript(script, in: nil, in: .page) { [weak self] result in
            guard let self else { return }
            let page = (try? result.get()) as? String ?? "{\"error\": \"the page didn't answer\"}"
            let saved = self.store.values.filter { $0.key.lowercased().contains("phone") || $0.key.hasSuffix(".enabled") || $0.key.hasSuffix("settings") }
                .mapValues { $0.count > 300 ? String($0.prefix(300)) + "…" : $0 }
            let savedText = (try? JSONSerialization.data(withJSONObject: saved, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            let replies = Self.replySummary(self.store.values["wmeStudio.scheduledReplies.v1"], linked: self.store.values["wmeStudio.cloudSync.v1"] != nil)
            let text = "WME Studio app \(self.appVersion), \(self.bundle.map { "\($0.name) \($0.version)" } ?? "no Studio")\(self.studioOff ? " (off)" : "")\niOS \(UIDevice.current.systemVersion), \(UIDevice.current.model)\npage: \(page)\nsaved: \(savedText)\nreplies: \(replies)"
            UIPasteboard.general.string = text
            let alert = UIAlertController(title: "Copied", message: "Paste it into the chat.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            self.present(alert, animated: true)
        }
    }

    /// Scheduled replies, for a bug report: counts, what's due, and what is waiting to reach my server. Never the
    /// replies' words, and never Cloud Sync's key (only whether one is saved).
    private static func replySummary(_ stored: String?, linked: Bool) -> String {
        guard let stored, let data = stored.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return "{\"stored\": false, \"cloudSyncSaved\": \(linked)}"
        }
        let now = Date().timeIntervalSince1970 * 1000
        let jobs = (value["jobs"] as? [String: Any] ?? [:]).values.compactMap { $0 as? [String: Any] }
        var states: [String: Int] = [:]
        for job in jobs { states[job["state"] as? String ?? "?", default: 0] += 1 }
        let due = jobs.filter { ($0["state"] as? String) == "queued" && (($0["dueAt"] as? NSNumber)?.doubleValue ?? .infinity) <= now }
        let sample: [[String: Any]] = due.prefix(4).map { job in
            let history = (job["history"] as? [[Any]] ?? []).suffix(3).map { entry in entry.prefix(2).map { "\($0)" }.joined(separator: " ") }
            return ["stack": job["stackId"] is String, "localOnly": job["localOnly"] as? Bool ?? false, "unreadable": job["unreadable"] as? Bool ?? false,
                    "dirty": job["dirty"] as? Bool ?? false, "attempts": job["attempts"] ?? 0, "reason": job["reason"] ?? "", "nextTryAt": job["nextTryAt"] ?? NSNull(),
                    "hasText": !((job["text"] as? String) ?? "").isEmpty, "expectMe": (job["expect"] as? [String: Any])?["me"] ?? NSNull(), "history": history]
        }
        let outbox: [[String: Any]] = (value["outbox"] as? [[String: Any]] ?? []).prefix(6).map { item in
            ["op": item["op"] ?? "?", "at": item["at"] ?? 0, "jobs": (item["jobs"] as? [Any])?.count ?? 1, "result": item["result"] ?? NSNull(), "action": item["action"] ?? NSNull()]
        }
        let stacks = (value["stacks"] as? [String: Any] ?? [:]).values.compactMap { ($0 as? [String: Any])?["state"] as? String }
        let summary: [String: Any] = [
            "mode": value["mode"] ?? "", "since": value["since"] ?? "", "cloudSyncSaved": linked, "states": states, "due": due.count,
            "dueSample": sample, "outbox": (value["outbox"] as? [Any])?.count ?? 0, "outboxHead": outbox, "stacks": stacks
        ]
        guard JSONSerialization.isValidJSONObject(summary), let out = try? JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys]) else { return "{}" }
        return String(data: out, encoding: .utf8) ?? "{}"
    }

    private func showMenu() {
        guard presentedViewController == nil else { return }
        let title = bundle.map { "\($0.name) \($0.version)" } ?? "WME Studio"
        let sheet = UIAlertController(title: title, message: "App \(appVersion)", preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Reload the editor", style: .default) { [weak self] _ in self?.reloadEditor() })
        if loader.customAddress != nil || StudioLoader.builtIn() == nil {
            sheet.addAction(UIAlertAction(title: "Check for a newer Studio", style: .default) { [weak self] _ in self?.updateNow() })
        }
        for item in menuItems {
            sheet.addAction(UIAlertAction(title: item.name, style: .default) { [weak self] _ in
                self?.webView.evaluateJavaScript("window.__wsAppMenuRun && window.__wsAppMenuRun(\(item.id))", in: nil, in: .page) { _ in }
            })
        }
        sheet.addAction(UIAlertAction(title: "Copy details for a bug report", style: .default) { [weak self] _ in self?.copyDetails() })
        sheet.addAction(UIAlertAction(title: "Studio file address…", style: .default) { [weak self] _ in self?.askForAddress() })
        sheet.addAction(UIAlertAction(title: studioOff ? "Turn Studio back on" : "Open the editor without Studio", style: .default) { [weak self] _ in
            guard let self else { return }
            self.studioOff.toggle()
            self.reloadEditor()
        })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        present(sheet, animated: true)
    }

    private func updateNow() {
        cover.show(text: "Getting WME Studio")
        Task {
            do {
                let fresh = try await loader.fetch()
                pendingBundle = fresh
                reloadEditor()
            } catch {
                cover.hide()
                let alert = UIAlertController(title: "No newer Studio", message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                present(alert, animated: true)
            }
        }
    }

    private func askForAddress() {
        let alert = UIAlertController(
            title: "Studio file address",
            message: "Paste the install link of a WME Studio beta, from the Beta page. Leave it empty to use the Studio that came with the app.",
            preferredStyle: .alert
        )
        alert.addTextField { [weak self] field in
            field.text = self?.loader.customAddress
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Use it", style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            self.loader.customAddress = alert?.textFields?.first?.text
            self.loader.forget()
            if self.loader.customAddress == nil, let builtIn = StudioLoader.builtIn() {
                self.use(builtIn)
                self.reloadEditor()
                return
            }
            self.cover.show(text: "Getting WME Studio")
            Task { await self.firstDownload() }
        })
        present(alert, animated: true)
    }

    private func showNotice(_ text: String) {
        notice?.removeFromSuperview()
        var configuration = UIButton.Configuration.filled()
        configuration.title = text
        configuration.baseBackgroundColor = UIColor(red: 0.24, green: 0.48, blue: 1, alpha: 1)
        configuration.baseForegroundColor = .white
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.reloadEditor() })
        button.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            button.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
            button.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 16)
        ])
        notice = button
    }

    // MARK: Messages from the page

    fileprivate func received(_ message: WKScriptMessage) {
        let body = message.body as? [String: Any] ?? [:]
        switch message.name {
        case "wsstore":
            guard let key = body["key"] as? String else { return }
            if body["op"] as? String == "delete" { store.delete(key) }
            else if let value = body["value"] as? String { store.set(key, value) }
        case "wsclip":
            UIPasteboard.general.string = body["text"] as? String ?? ""
        case "wsopen":
            if let address = body["url"] as? String, let url = URL(string: address) { openOutside(url) }
        case "wsmenu":
            let items = body["items"] as? [[String: Any]] ?? []
            menuItems = items.compactMap { item in
                guard let id = (item["id"] as? NSNumber)?.intValue, let name = item["name"] as? String else { return nil }
                return (id, name)
            }
        case "wsapp":
            if body["op"] as? String == "menu" { showMenu() }
        case "wsxhrAbort":
            if let id = (body["id"] as? NSNumber)?.intValue { requests.abort(id) }
        default:
            break
        }
    }

    fileprivate func received(_ message: WKScriptMessage, reply: @escaping (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any] else { reply(nil, "Unknown request"); return }
        if message.name == "wsnative" { native(body, reply: reply); return }
        guard message.name == "wsxhr" else { reply(nil, "Unknown request"); return }
        requests.send(body) { answer in reply(answer, nil) }
    }

    // MARK: Notifications and the camera, for Studio

    private func native(_ body: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        switch body["op"] as? String {
        case "push-status":
            PushManager.shared.status { reply($0, nil) }
        case "push-enable":
            PushManager.shared.enable { reply($0, nil) }
        case "push-settings":
            PushManager.shared.openSettings(); reply(["ok": true], nil)
        case "pending":
            reply(PushManager.shared.takePending() ?? [:], nil)
        case "camera":
            guard presentedViewController == nil else { reply(nil, "The camera is already open"); return }
            let camera = CameraViewController(mode: body["mode"] as? String ?? "sign")
            camera.finished = { result in reply(result ?? ["cancelled": true], nil) }
            present(camera, animated: true)
        default:
            reply(nil, "Unknown request")
        }
    }

    /// A notification (or its Open / Reply button) was tapped: Studio opens the request. If the editor isn't up yet,
    /// Studio takes it when it starts ("pending").
    @objc private func notificationOpened(_ note: Notification) {
        guard let data = note.userInfo as? [String: Any], !studioOff, let url = webView.url, isEditorSite(url),
              let json = try? JSONSerialization.data(withJSONObject: data), let text = String(data: json, encoding: .utf8) else { return }
        let script = "window.__wsAppOpen ? (window.__wsAppOpen(\(text)), true) : false"
        webView.evaluateJavaScript(script) { result, _ in
            if (result as? Bool) == true { _ = PushManager.shared.takePending() }
        }
    }

    // MARK: Leaving the editor

    /// Google's and Apple's sign-in pages, which the editor's sign-in goes through.
    private func isSignInSite(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "accounts.google.com" || host.hasSuffix(".google.com") || host == "accounts.youtube.com"
            || host == "appleid.apple.com" || isEditorSite(url)
    }

    private func isEditorSite(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "waze.com" || host.hasSuffix(".waze.com")
    }

    private func openOutside(_ url: URL) {
        if url.scheme == "http" || url.scheme == "https" {
            let safari = SFSafariViewController(url: url)
            safari.preferredControlTintColor = UIColor(named: "AccentColor")
            present(safari, animated: true)
        } else {
            UIApplication.shared.open(url)
        }
    }
}

// MARK: - The app's own sign-in page

extension EditorViewController {
    private func isSignInPage(_ url: URL?) -> Bool {
        guard let url, let host = url.host?.lowercased(), host == "waze.com" || host.hasSuffix(".waze.com") else { return false }
        let path = url.path.lowercased()
        return path.contains("/signin") || path.contains("/login")
    }

    /// True when the editor page shows Waze's sign-in box (an iframe of its /signin page).
    static let signInBoxCheck = """
    (() => {
      const box = [...document.querySelectorAll('iframe')].find(f => /\\/signin/i.test(f.src || ''));
      if (!box) return false;
      const r = box.getBoundingClientRect(), s = getComputedStyle(box);
      return r.width > 40 && r.height > 40 && s.display !== 'none' && s.visibility !== 'hidden' && s.opacity !== '0';
    })()
    """

    /// Shows the app's sign-in page while Waze's is open behind it.
    // MARK: Opening screen

    /// The editor is ready to show once WME has its map and data, and Studio has put its look on the page. The
    /// opening screen stays up until then (at most 15 seconds after the page loaded), so the plain editor never shows.
    private func readyCheck() -> String {
        let studio = studioOff ? "true" : "document.documentElement.getAttribute('data-wme-studio') === 'on'"
        return """
        (() => { try {
          const W = window.W;
          if (!W || !W.map || !W.model || !W.model.segments) return false;
          const state = W.userscripts && W.userscripts.state;
          if (state && 'isReady' in state && !state.isReady) return false;
          return \(studio);
        } catch (_) { return false; } })()
        """
    }

    private func watchForReady() {
        guard cover.isShowing, readyWatch == nil else { return }
        readyDeadline = Date().addingTimeInterval(15)
        readyWatch = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in self?.checkReady() }
        checkReady()
    }

    private func checkReady() {
        guard cover.isShowing else { stopReadyWatch(); return }
        if onSignIn || Date() > readyDeadline {
            stopReadyWatch()
            cover.finish()
            return
        }
        guard let url = webView.url, isEditorSite(url) else { return }
        webView.evaluateJavaScript(readyCheck()) { [weak self] result, _ in
            guard let self, (result as? Bool) == true, self.cover.isShowing else { return }
            self.stopReadyWatch()
            self.cover.finish()
        }
    }

    private func stopReadyWatch() {
        readyWatch?.invalidate()
        readyWatch = nil
    }

    func syncSignIn() {
        if isSignInPage(webView.url) { applySignIn(true); return }
        guard let url = webView.url, isEditorSite(url) else { applySignIn(false); return }
        webView.evaluateJavaScript(Self.signInBoxCheck) { [weak self] result, _ in
            self?.applySignIn((result as? Bool) == true)
        }
    }

    private func applySignIn(_ shown: Bool) {
        onSignIn = shown
        // Waze's sign-in is ready to use: the opening screen opens onto it straight away.
        if shown, cover.isShowing { stopReadyWatch(); cover.finish() }
        if !shown { preferWebSignIn = false }
        if shown && !preferWebSignIn {
            if signInView == nil { buildSignIn() }
        } else if let view = signInView {
            signInTimer?.invalidate()
            UIView.animate(withDuration: 0.25, animations: { view.alpha = 0 }) { _ in view.removeFromSuperview() }
            signInView = nil
        }
    }

    private func buildSignIn() {
        let sign = SignInView()
        sign.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(sign, belowSubview: cover)
        NSLayoutConstraint.activate([
            sign.topAnchor.constraint(equalTo: view.topAnchor),
            sign.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            sign.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sign.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        sign.onSignIn = { [weak self] name, secret in self?.signIn(name: name, secret: secret) }
        sign.onGoogle = { [weak self] in self?.signInWithGoogle() }
        sign.onForgot = { [weak self] in self?.showWebSignIn(openForm: true) }
        sign.onUseWeb = { [weak self] in self?.showWebSignIn(openForm: false) }
        signInView = sign
    }

    private func showWebSignIn(openForm: Bool) {
        preferWebSignIn = true
        syncSignIn()
        if openForm { webView.callAsyncJavaScript(Self.pageHelpers + "pressText(/username|user name/i); return true;", arguments: [:], in: nil, in: .page) { _ in } }
    }

    /// Fills Waze's own form and presses its button. Waze's page then opens the editor, or stays with a message.
    private func signIn(name: String, secret: String) {
        let body = Self.pageHelpers + """
        if (!findDeep('input[type="password"]')) { pressText(/username|user name/i); }
        for (let i = 0; i < 30 && !findDeep('input[type="password"]') && !userField(); i++) await wait(100);
        let who = userField(), pass = findDeep('input[type="password"]');
        if (!who && !pass) return 'no-form';
        if (who) type(who, name);
        if (who && !pass) {
          pressSubmit(who);
          for (let i = 0; i < 40 && !findDeep('input[type="password"]'); i++) await wait(100);
          pass = findDeep('input[type="password"]');
          if (!pass) return 'no-password';
        }
        type(pass, secret);
        await wait(150);
        return pressSubmit(pass) ? 'sent' : 'no-button';
        """
        webView.callAsyncJavaScript(body, arguments: ["name": name, "secret": secret], in: nil, in: .page) { [weak self] result in
            guard let self, let sign = self.signInView else { return }
            switch result {
            case .success(let value) where (value as? String) == "sent":
                sign.clearPassword()
                // Still on the sign-in page after a while: Waze said no, or wants a check of its own.
                self.signInTimer?.invalidate()
                self.signInTimer = Timer.scheduledTimer(withTimeInterval: 9, repeats: false) { [weak self] _ in
                    guard let self, let sign = self.signInView, self.onSignIn else { return }
                    self.webView.callAsyncJavaScript(Self.pageHelpers + "return problemText();", arguments: [:], in: nil, in: .page) { result in
                        let said = (try? result.get()) as? String ?? ""
                        sign.show(problem: said.isEmpty ? "Waze didn’t sign you in. Check your username and password, or finish on Waze’s page." : said, offeringWeb: true)
                    }
                }
            default:
                sign.show(problem: "This sign-in page changed and the app can’t fill it. Use Waze’s page for now.", offeringWeb: true)
            }
        }
    }

    private func signInWithGoogle() {
        let body = Self.pageHelpers + "return pressText(/google/i) ? 'pressed' : 'none';"
        webView.callAsyncJavaScript(body, arguments: [:], in: nil, in: .page) { [weak self] result in
            guard let self else { return }
            if ((try? result.get()) as? String) != "pressed" { self.showWebSignIn(openForm: false) }
        }
    }

    /// Small helpers for Waze's sign-in page, whose fields may sit inside its components' shadow roots.
    static let pageHelpers = """
    const wait = ms => new Promise(done => setTimeout(done, ms));
    // On the editor, Waze's sign-in sits in an iframe of the same site: work inside it.
    const signInDoc = () => {
      const box = [...document.querySelectorAll('iframe')].find(f => /\\/signin/i.test(f.src || ''));
      try { return (box && box.contentDocument) || document; } catch (_) { return document; }
    };
    const allDeep = (selector, root = signInDoc(), found = []) => {
      for (const node of root.querySelectorAll(selector)) found.push(node);
      for (const host of root.querySelectorAll('*')) if (host.shadowRoot) allDeep(selector, host.shadowRoot, found);
      return found;
    };
    const visible = node => { const box = node.getBoundingClientRect(); return box.width > 0 && box.height > 0; };
    const findDeep = selector => allDeep(selector).find(visible) || null;
    const userField = () => allDeep('input').filter(visible).find(input => /username|email|user/i.test((input.name || '') + ' ' + (input.autocomplete || '') + ' ' + (input.id || '') + ' ' + (input.placeholder || '')) || input.type === 'email') || allDeep('input[type="text"]').find(visible) || null;
    const type = (input, value) => {
      const win = input.ownerDocument.defaultView || window;
      const setter = Object.getOwnPropertyDescriptor(win.HTMLInputElement.prototype, 'value').set;
      input.focus();
      setter.call(input, value);
      input.dispatchEvent(new win.Event('input', { bubbles: true, composed: true }));
      input.dispatchEvent(new win.Event('change', { bubbles: true, composed: true }));
    };
    const label = node => ((node.innerText || node.textContent || node.value || node.getAttribute('aria-label') || '') + '').trim();
    const pressText = pattern => {
      const target = allDeep('button, wz-button, [role="button"], a, input[type="submit"]').filter(visible).find(node => pattern.test(label(node)));
      if (!target) return false;
      (target.shadowRoot?.querySelector('button') || target).click();
      return true;
    };
    const pressSubmit = field => {
      const form = field.closest('form');
      const buttons = allDeep('button, wz-button, [role="button"], input[type="submit"]').filter(visible).filter(node => !/google|apple|facebook|forgot|username/i.test(label(node)));
      const target = buttons.find(node => node.type === 'submit') || buttons.find(node => /sign in|log in|login|continue|next|submit/i.test(label(node)));
      if (target) { (target.shadowRoot?.querySelector('button') || target).click(); return true; }
      if (form) { form.requestSubmit ? form.requestSubmit() : form.submit(); return true; }
      return false;
    };
    const problemText = () => (allDeep('[role="alert"], [class*="error" i], [class*="Error"]').filter(visible).map(node => label(node)).find(text => text.length > 3 && text.length < 200) || '');
    """
}

// MARK: - Navigation and the page's own dialogs

extension EditorViewController: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.allow); return }
        let mainFrame = navigationAction.targetFrame?.isMainFrame ?? false
        if !mainFrame { decisionHandler(.allow); return }

        if url.scheme != "http" && url.scheme != "https" && url.scheme != "about" && url.scheme != "blob" && url.scheme != "data" {
            decisionHandler(.cancel)
            UIApplication.shared.open(url)
            return
        }
        if (url.scheme == "http" || url.scheme == "https") && !isEditorSite(url) && !isSignInSite(url) {
            decisionHandler(.cancel)
            openOutside(url)
            return
        }
        // A new page in the editor: Studio goes on it with the latest saved values.
        installScript()
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        syncSignIn()
        watchForReady()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        syncSignIn()
        if cover.isShowing, let url = webView.url, isEditorSite(url), !isSignInPage(url) { cover.say("Loading the map") }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        stopReadyWatch()
        cover.hide()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        stopReadyWatch()
        cover.hide()
        let code = (error as NSError).code
        guard code != NSURLErrorCancelled, code != 102 else { return }
        let alert = UIAlertController(title: "The editor didn’t open", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Try again", style: .default) { [weak self] _ in self?.openEditor() })
        present(alert, animated: true)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        installScript()
        webView.reload()
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let url = navigationAction.request.url
        if let url, isEditorSite(url), url.path.contains("editor") {
            webView.load(URLRequest(url: url))
            return nil
        }
        // "Sign in with Google" opens Google in a small window that tells the editor when you're signed in. It opens
        // inside the app as a sheet, still joined to the editor (in Safari it couldn't answer the editor).
        if url == nil || url?.scheme == "about" || url?.absoluteString.isEmpty == true || url.map(isSignInSite) == true {
            let popup = PopupViewController(configuration: configuration)
            let sheet = UINavigationController(rootViewController: popup)
            sheet.modalPresentationStyle = .pageSheet
            (presentedViewController ?? self).present(sheet, animated: true)
            return popup.webView
        }
        if let url { openOutside(url) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        presentOrSkip(alert) { completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        presentOrSkip(alert) { completionHandler(false) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in completionHandler(alert?.textFields?.first?.text) })
        presentOrSkip(alert) { completionHandler(nil) }
    }

    /// The page's dialog, unless another one is already showing (the page then gets the "no" answer).
    private func presentOrSkip(_ alert: UIAlertController, otherwise: () -> Void) {
        guard presentedViewController == nil, view.window != nil else { otherwise(); return }
        present(alert, animated: true)
    }
}

/// Passes the page's messages on without the web view keeping the editor alive forever.
private final class ScriptHandler: NSObject, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
    weak var owner: EditorViewController?
    init(_ owner: EditorViewController) { self.owner = owner }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.received(message)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard let owner else { replyHandler(nil, "The editor has closed"); return }
        owner.received(message, reply: replyHandler)
    }
}

/// A window the editor opened for signing in (Google's), shown as a sheet. It closes itself when the page closes
/// it, which is how Google says the sign-in is done.
final class PopupViewController: UIViewController, WKUIDelegate, WKNavigationDelegate {
    let webView: WKWebView

    init(configuration: WKWebViewConfiguration) {
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        webView.uiDelegate = self
        webView.navigationDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        title = "Sign in"
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        title = webView.url?.host ?? "Sign in"
    }

    func webViewDidClose(_ webView: WKWebView) {
        dismiss(animated: true)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        if presentedViewController == nil { present(alert, animated: true) } else { completionHandler() }
    }
}
