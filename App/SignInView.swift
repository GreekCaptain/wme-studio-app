import UIKit

/// The app's own sign-in page. It shows over Waze's sign-in page, which stays behind it: the app fills Waze's own
/// form and presses its buttons, so the password only ever goes to Waze.
final class SignInView: UIView, UITextFieldDelegate {
    var onSignIn: ((String, String) -> Void)?
    var onGoogle: (() -> Void)?
    var onForgot: (() -> Void)?
    var onUseWeb: (() -> Void)?

    private let scroll = UIScrollView()
    private let username = SignInField(symbol: "person", placeholder: "Username")
    private let password = SignInField(symbol: "lock", placeholder: "Password")
    private let signIn = UIButton(type: .system)
    private let google = UIButton(type: .system)
    private let message = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let useWeb = UIButton(type: .system)

    private static let accent = UIColor(red: 0x3D / 255, green: 0x7B / 255, blue: 1, alpha: 1)
    private static let card = UIColor(red: 0x16 / 255, green: 0x1E / 255, blue: 0x31 / 255, alpha: 1)
    private static let muted = UIColor(red: 0x9A / 255, green: 0xA6 / 255, blue: 0xBD / 255, alpha: 1)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(named: "LaunchBackground")

        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.keyboardDismissMode = .interactive
        scroll.alwaysBounceVertical = true
        addSubview(scroll)

        let mark = UIImageView(image: UIImage(named: "StudioMark"))
        mark.contentMode = .scaleAspectFit
        mark.layer.cornerRadius = 18
        mark.layer.cornerCurve = .continuous
        mark.clipsToBounds = true

        let title = UILabel()
        title.text = "Sign in to the editor"
        title.font = .systemFont(ofSize: 28, weight: .bold)
        title.textColor = .white
        title.textAlignment = .center
        title.adjustsFontForContentSizeCategory = true

        let subtitle = UILabel()
        subtitle.text = "Use your Waze account. You stay signed in on this \(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")."
        subtitle.font = .preferredFont(forTextStyle: .subheadline)
        subtitle.textColor = Self.muted
        subtitle.textAlignment = .center
        subtitle.numberOfLines = 0

        username.field.textContentType = .username
        username.field.autocapitalizationType = .none
        username.field.autocorrectionType = .no
        username.field.returnKeyType = .next
        username.field.delegate = self
        password.field.textContentType = .password
        password.field.isSecureTextEntry = true
        password.field.returnKeyType = .go
        password.field.delegate = self
        password.showsEye = true

        let fields = UIStackView(arrangedSubviews: [username, SignInRule(), password])
        fields.axis = .vertical
        fields.backgroundColor = Self.card
        fields.layer.cornerRadius = 14
        fields.layer.cornerCurve = .continuous
        fields.layer.borderWidth = 1
        fields.layer.borderColor = UIColor(white: 1, alpha: 0.06).cgColor

        var filled = UIButton.Configuration.filled()
        filled.title = "Sign in"
        filled.baseBackgroundColor = Self.accent
        filled.baseForegroundColor = .white
        filled.background.cornerRadius = 14
        filled.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming; outgoing.font = .systemFont(ofSize: 17, weight: .semibold); return outgoing
        }
        signIn.configuration = filled
        signIn.addAction(UIAction { [weak self] _ in self?.submit() }, for: .primaryActionTriggered)

        let forgot = UIButton(type: .system)
        var plain = UIButton.Configuration.plain()
        plain.title = "Forgot your password?"
        plain.baseForegroundColor = UIColor(red: 0x6F / 255, green: 0xA0 / 255, blue: 1, alpha: 1)
        forgot.configuration = plain
        forgot.addAction(UIAction { [weak self] _ in self?.onForgot?() }, for: .primaryActionTriggered)

        let or = SignInDivider(text: "or")

        var white = UIButton.Configuration.filled()
        white.title = "Continue with Google"
        white.image = UIImage(named: "GoogleG")?.withRenderingMode(.alwaysOriginal)
        white.imagePadding = 12
        white.baseBackgroundColor = .white
        white.baseForegroundColor = UIColor(white: 0.12, alpha: 1)
        white.background.cornerRadius = 14
        white.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming; outgoing.font = .systemFont(ofSize: 17, weight: .semibold); return outgoing
        }
        google.configuration = white
        google.addAction(UIAction { [weak self] _ in self?.endEditing(true); self?.onGoogle?() }, for: .primaryActionTriggered)

        message.font = .preferredFont(forTextStyle: .footnote)
        message.textColor = UIColor(red: 1, green: 0.55, blue: 0.55, alpha: 1)
        message.textAlignment = .center
        message.numberOfLines = 0
        message.isHidden = true

        spinner.color = .white
        spinner.hidesWhenStopped = true

        var webLink = UIButton.Configuration.plain()
        webLink.title = "Use Waze's sign-in page instead"
        webLink.baseForegroundColor = UIColor(red: 0x6F / 255, green: 0xA0 / 255, blue: 1, alpha: 1)
        useWeb.configuration = webLink
        useWeb.isHidden = true
        useWeb.addAction(UIAction { [weak self] _ in self?.onUseWeb?() }, for: .primaryActionTriggered)

        let foot = UILabel()
        let footText = NSMutableAttributedString(string: "Your password goes straight to Waze.\n", attributes: [.foregroundColor: UIColor(red: 0x5F / 255, green: 0x6B / 255, blue: 0x82 / 255, alpha: 1)])
        footText.append(NSAttributedString(string: "WME Studio", attributes: [.foregroundColor: UIColor(red: 0x8E / 255, green: 0xA0 / 255, blue: 0xC0 / 255, alpha: 1)]))
        footText.append(NSAttributedString(string: " is made by an editor, not by Waze.", attributes: [.foregroundColor: UIColor(red: 0x5F / 255, green: 0x6B / 255, blue: 0x82 / 255, alpha: 1)]))
        foot.attributedText = footText
        foot.font = .systemFont(ofSize: 12.5)
        foot.textAlignment = .center
        foot.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [mark, title, subtitle, fields, signIn, message, useWeb, spinner, forgot, or, google])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 16
        stack.setCustomSpacing(22, after: mark)
        stack.setCustomSpacing(8, after: title)
        stack.setCustomSpacing(28, after: subtitle)
        stack.setCustomSpacing(4, after: forgot)
        stack.setCustomSpacing(18, after: or)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        foot.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(foot)

        let readable = scroll.frameLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),

            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 56),
            stack.centerXAnchor.constraint(equalTo: readable.centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: readable.widthAnchor, constant: -44),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 420),

            foot.topAnchor.constraint(greaterThanOrEqualTo: stack.bottomAnchor, constant: 32),
            foot.centerXAnchor.constraint(equalTo: readable.centerXAnchor),
            foot.widthAnchor.constraint(equalTo: stack.widthAnchor),
            foot.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            scroll.contentLayoutGuide.heightAnchor.constraint(greaterThanOrEqualTo: readable.heightAnchor),

            mark.heightAnchor.constraint(equalToConstant: 76),
            signIn.heightAnchor.constraint(equalToConstant: 52),
            google.heightAnchor.constraint(equalToConstant: 52)
        ])
        // As wide as the screen allows, but no wider than 420 points (an iPad).
        let wide = stack.widthAnchor.constraint(equalTo: readable.widthAnchor, constant: -44)
        wide.priority = .defaultHigh
        wide.isActive = true

        NotificationCenter.default.addObserver(self, selector: #selector(keyboard(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard)))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func dismissKeyboard() { endEditing(true) }

    @objc private func keyboard(_ note: Notification) {
        guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let overlap = max(0, bounds.maxY - convert(end, from: nil).minY)
        scroll.contentInset.bottom = overlap
        scroll.verticalScrollIndicatorInsets.bottom = overlap
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === username.field { password.field.becomeFirstResponder() } else { submit() }
        return true
    }

    private func submit() {
        let name = username.field.text?.trimmingCharacters(in: .whitespaces) ?? ""
        let secret = password.field.text ?? ""
        guard !name.isEmpty else { show(problem: "Type your Waze username."); username.field.becomeFirstResponder(); return }
        guard !secret.isEmpty else { show(problem: "Type your password."); password.field.becomeFirstResponder(); return }
        endEditing(true)
        setBusy(true)
        onSignIn?(name, secret)
    }

    func setBusy(_ busy: Bool) {
        signIn.isEnabled = !busy
        google.isEnabled = !busy
        if busy { message.isHidden = true; useWeb.isHidden = true; spinner.startAnimating() } else { spinner.stopAnimating() }
    }

    func show(problem: String) {
        setBusy(false)
        message.text = problem
        message.isHidden = false
    }

    /// A problem only Waze's own page can solve (a check it wants, a message it shows): offers that page.
    func show(problem: String, offeringWeb: Bool) {
        show(problem: problem)
        useWeb.isHidden = !offeringWeb
    }

    func clearPassword() { password.field.text = "" }
}

/// One row of the fields card: an icon, the text field, and for the password an eye that shows it.
private final class SignInField: UIView {
    let field = UITextField()
    private let eye = UIButton(type: .system)
    var showsEye = false { didSet { eye.isHidden = !showsEye } }

    init(symbol: String, placeholder: String) {
        super.init(frame: .zero)
        let icon = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)))
        icon.tintColor = UIColor(red: 0x7F / 255, green: 0x8B / 255, blue: 0xA3 / 255, alpha: 1)
        icon.contentMode = .center
        field.font = .systemFont(ofSize: 17)
        field.textColor = UIColor(red: 0xE8 / 255, green: 0xED / 255, blue: 0xF5 / 255, alpha: 1)
        field.tintColor = UIColor(red: 0x3D / 255, green: 0x7B / 255, blue: 1, alpha: 1)
        field.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [.foregroundColor: UIColor(red: 0x5F / 255, green: 0x6B / 255, blue: 0x82 / 255, alpha: 1)])
        field.clearButtonMode = .never
        eye.setImage(UIImage(systemName: "eye"), for: .normal)
        eye.tintColor = icon.tintColor
        eye.isHidden = true
        eye.accessibilityLabel = "Show password"
        eye.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.field.isSecureTextEntry.toggle()
            self.eye.setImage(UIImage(systemName: self.field.isSecureTextEntry ? "eye" : "eye.slash"), for: .normal)
            self.eye.accessibilityLabel = self.field.isSecureTextEntry ? "Show password" : "Hide password"
        }, for: .primaryActionTriggered)
        let row = UIStackView(arrangedSubviews: [icon, field, eye])
        row.spacing = 12
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 52),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            icon.widthAnchor.constraint(equalToConstant: 22),
            eye.widthAnchor.constraint(equalToConstant: 36),
            eye.heightAnchor.constraint(equalToConstant: 36)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// The line between the two fields, starting under the text (as in Settings).
private final class SignInRule: UIView {
    init() {
        super.init(frame: .zero)
        let line = UIView()
        line.backgroundColor = UIColor(white: 1, alpha: 0.07)
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 1),
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 50),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.topAnchor.constraint(equalTo: topAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// "—— or ——"
private final class SignInDivider: UIView {
    init(text: String) {
        super.init(frame: .zero)
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = UIColor(red: 0x6B / 255, green: 0x76 / 255, blue: 0x90 / 255, alpha: 1)
        let left = UIView(), right = UIView()
        for line in [left, right] { line.backgroundColor = UIColor(white: 1, alpha: 0.09) }
        let row = UIStackView(arrangedSubviews: [left, label, right])
        row.spacing = 12
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            left.heightAnchor.constraint(equalToConstant: 1),
            right.heightAnchor.constraint(equalToConstant: 1),
            left.widthAnchor.constraint(equalTo: right.widthAnchor),
            heightAnchor.constraint(equalToConstant: 20)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
