import UIKit

/// The opening screen. It covers the editor completely while Studio and the map load: the Studio S is traced, a
/// light runs along it while the editor loads, the S lights up once the map is ready, and the editor then opens out
/// of the logo in a growing circle. Nothing of the map shows before that.
final class LoadingCover: UIView {
    /// True from `show` until the cover is gone again.
    private(set) var isShowing = false

    /// The small line at the bottom, such as "5.0".
    var versionText: String = "" {
        didSet { version.text = versionText }
    }

    // The logo is drawn in a 120 × 120 box, as in the Studio mark, then shrunk to 80 % around its centre.
    private static let box: CGFloat = 120
    private static let stroke: CGFloat = 23 * 0.8
    private static let fullLength: CGFloat = 296 * 0.8

    private let backdrop = CAGradientLayer()
    private let logo = CALayer()
    private let baseTop = CAShapeLayer()
    private let baseBottom = CAShapeLayer()
    private let runMask = CAShapeLayer()
    private let run = CAGradientLayer()
    private let litTop = CAShapeLayer()
    private let litBottom = CAShapeLayer()
    private let pulse = CAGradientLayer()
    private let reveal = CAShapeLayer()
    private let word = UILabel()
    private let status = UILabel()
    private let version = UILabel()

    private var shownAt = Date()
    private var finishing = false
    private var generation = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        backgroundColor = UIColor(named: "LaunchBackground")
        isAccessibilityElement = true
        accessibilityTraits = .updatesFrequently

        backdrop.type = .radial
        backdrop.colors = [Self.color(0x15214a).cgColor, Self.color(0x0c1430).cgColor, Self.color(0x070b16).cgColor]
        backdrop.locations = [0, 0.55, 1]
        layer.addSublayer(backdrop)

        logo.bounds = CGRect(x: 0, y: 0, width: Self.box, height: Self.box)
        layer.addSublayer(logo)

        pulse.type = .radial
        pulse.colors = [Self.color(0x3d7bff, alpha: 0.38).cgColor, Self.color(0x3d7bff, alpha: 0).cgColor]
        pulse.locations = [0, 0.96]
        pulse.startPoint = CGPoint(x: 0.5, y: 0.5)
        pulse.endPoint = CGPoint(x: 1, y: 1)
        pulse.bounds = CGRect(x: 0, y: 0, width: 150, height: 150)
        pulse.position = CGPoint(x: Self.box / 2, y: Self.box / 2)
        pulse.opacity = 0
        logo.addSublayer(pulse)

        let top = Self.path("M97 23H23V60H45")
        let bottom = Self.path("M75 60H97V97H23")
        let whole = Self.path("M97 23H23V60H97V97H23")

        for (shape, path) in [(baseTop, top), (baseBottom, bottom)] {
            Self.style(shape, path: path, color: Self.color(0x1f2d57))
            logo.addSublayer(shape)
        }

        // The light that runs along the S: a short dash of a soft blue gradient, moving from one end to the other.
        Self.style(runMask, path: whole, color: .black)
        runMask.lineDashPattern = [NSNumber(value: Double(Self.fullLength * 46 / 296)), NSNumber(value: Double(Self.fullLength * 300 / 296))]
        run.frame = logo.bounds
        run.colors = [Self.color(0x9cc0ff).cgColor, Self.color(0x3d7bff).cgColor]
        run.startPoint = CGPoint(x: 0, y: 0)
        run.endPoint = CGPoint(x: 1, y: 1)
        run.mask = runMask
        run.opacity = 0
        logo.addSublayer(run)

        Self.style(litTop, path: top, color: .white)
        Self.style(litBottom, path: bottom, color: Self.color(0x3d7bff))
        for shape in [litTop, litBottom] {
            shape.strokeEnd = 0
            logo.addSublayer(shape)
        }

        word.attributedText = NSAttributedString(string: "WME Studio", attributes: [
            .font: UIFont.systemFont(ofSize: 22, weight: .semibold),
            .foregroundColor: Self.color(0xeef2fb),
            .kern: -0.2
        ])
        word.textAlignment = .center
        status.font = .systemFont(ofSize: 14, weight: .medium)
        status.textColor = Self.color(0x8e9bb6)
        status.textAlignment = .center
        version.font = .systemFont(ofSize: 12, weight: .medium)
        version.textColor = Self.color(0x4d5a78)
        version.textAlignment = .center
        for label in [word, status, version] { addSubview(label) }

        reveal.fillRule = .evenOdd
        reveal.fillColor = UIColor.black.cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = bounds
        // The light sits behind the logo, a little above the middle of the screen.
        let centre = logoCentre
        backdrop.startPoint = CGPoint(x: 0.5, y: 0.42)
        backdrop.endPoint = CGPoint(x: 0.5 + 0.7, y: 0.42 + 0.45)
        logo.position = centre
        if reveal.animation(forKey: "open") == nil { reveal.frame = bounds }
        CATransaction.commit()

        word.frame = CGRect(x: 16, y: centre.y + 84, width: bounds.width - 32, height: 28)
        let bottom = bounds.height - safeAreaInsets.bottom
        status.frame = CGRect(x: 16, y: bottom - 44 - 20, width: bounds.width - 32, height: 20)
        version.frame = CGRect(x: 16, y: bottom - 16 - 16, width: bounds.width - 32, height: 16)
    }

    private var logoCentre: CGPoint { CGPoint(x: bounds.midX, y: (bounds.height * 0.42).rounded()) }

    // MARK: Showing

    /// Puts the cover up (playing the opening once), or only changes the line under it if it is already up.
    func show(text: String) {
        say(text)
        superview?.bringSubviewToFront(self)
        guard !isShowing else { return }
        generation += 1
        isShowing = true
        finishing = false
        isHidden = false
        alpha = 1
        layer.mask = nil
        shownAt = Date()
        playOpening()
    }

    /// Changes the line under the logo, fading from the old words to the new.
    func say(_ text: String) {
        guard status.text != text else { return }
        if status.text != nil, !isHidden {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.25
            status.layer.add(fade, forKey: "say")
        }
        status.text = text
        accessibilityLabel = "WME Studio. \(text)"
    }

    private func playOpening() {
        let now = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        logo.removeAllAnimations()
        for shape in [baseTop, baseBottom, litTop, litBottom, runMask] { shape.removeAllAnimations() }
        [run, pulse].forEach { $0.removeAllAnimations() }
        [word, status, version].forEach { $0.layer.removeAllAnimations() }
        litTop.strokeEnd = 0
        litBottom.strokeEnd = 0
        pulse.opacity = 0

        if UIAccessibility.isReduceMotionEnabled {
            baseTop.strokeEnd = 1
            baseBottom.strokeEnd = 1
            run.opacity = 0
            return
        }

        // The S is traced, top half first.
        baseTop.strokeEnd = 1
        baseBottom.strokeEnd = 1
        baseTop.add(Self.draw(at: now + 0.45, duration: 0.55, timing: CAMediaTimingFunction(name: .easeOut)), forKey: "trace")
        baseBottom.add(Self.draw(at: now + 0.65, duration: 0.55, timing: CAMediaTimingFunction(name: .easeOut)), forKey: "trace")

        // The name rises in under it.
        let rise = CABasicAnimation(keyPath: "transform.translation.y")
        rise.fromValue = 8
        rise.toValue = 0
        let appear = CABasicAnimation(keyPath: "opacity")
        appear.fromValue = 0
        appear.toValue = 1
        let group = CAAnimationGroup()
        group.animations = [rise, appear]
        group.duration = 0.6
        group.beginTime = now + 0.6
        group.fillMode = .backwards
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        word.layer.add(group, forKey: "rise")
        version.layer.add(Self.fade(from: 0, to: 1, at: now + 0.8, duration: 0.6), forKey: "appear")

        // While the editor loads, a light keeps running along the S.
        run.opacity = 1
        run.add(Self.fade(from: 0, to: 1, at: now + 1.0, duration: 0.3), forKey: "appear")
        let travel = CABasicAnimation(keyPath: "lineDashPhase")
        let dash = Self.fullLength * 46 / 296
        travel.fromValue = dash
        travel.toValue = -Self.fullLength * 300 / 296
        travel.duration = 1.35
        travel.repeatCount = .infinity
        travel.beginTime = now + 1.0
        travel.timingFunction = CAMediaTimingFunction(name: .linear)
        runMask.add(travel, forKey: "travel")
    }

    // MARK: Opening the editor

    /// The editor is ready: the S lights up, then the editor opens out of the logo. Runs once per showing.
    func finish() {
        guard isShowing, !finishing else { return }
        finishing = true
        let showing = generation

        if UIAccessibility.isReduceMotionEnabled {
            say("Ready")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            litTop.strokeEnd = 1
            litBottom.strokeEnd = 1
            CATransaction.commit()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.generation == showing else { return }
                UIView.animate(withDuration: 0.35, animations: { self.alpha = 0 }) { _ in self.done(showing) }
            }
            return
        }

        // Let the opening play through at least once, so a fast load still looks finished.
        let wait = max(0, 1.2 - Date().timeIntervalSince(shownAt))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.generation == showing else { return }
            self.lightUp(showing)
        }
    }

    private func lightUp(_ showing: Int) {
        let now = CACurrentMediaTime()
        say("Ready")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        run.opacity = 0
        run.add(Self.fade(from: 1, to: 0, at: now, duration: 0.3), forKey: "gone")

        let ease = CAMediaTimingFunction(controlPoints: 0.3, 0.7, 0.2, 1)
        litTop.strokeEnd = 1
        litBottom.strokeEnd = 1
        litTop.add(Self.draw(at: now, duration: 0.45, timing: ease), forKey: "light")
        litBottom.add(Self.draw(at: now + 0.2, duration: 0.45, timing: ease), forKey: "light")

        // A soft round glow breathes out from behind the S.
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.6
        grow.toValue = 1.5
        let glow = CAKeyframeAnimation(keyPath: "opacity")
        glow.values = [0, 1, 0]
        glow.keyTimes = [0, 0.35, 1]
        let breathe = CAAnimationGroup()
        breathe.animations = [grow, glow]
        breathe.duration = 1.0
        breathe.beginTime = now + 0.35
        breathe.timingFunction = CAMediaTimingFunction(name: .easeOut)
        pulse.add(breathe, forKey: "pulse")

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.95) { [weak self] in
            guard let self, self.generation == showing else { return }
            self.openOut(showing)
        }
    }

    /// The editor appears through a circle that grows from the logo until it fills the screen.
    private func openOut(_ showing: Int) {
        let centre = logoCentre
        let far = [CGPoint(x: 0, y: 0), CGPoint(x: bounds.width, y: 0), CGPoint(x: 0, y: bounds.height), CGPoint(x: bounds.width, y: bounds.height)]
            .map { hypot($0.x - centre.x, $0.y - centre.y) }.max() ?? 1000
        let start = holePath(centre: centre, radius: 0.5)
        let end = holePath(centre: centre, radius: far + 4)

        reveal.frame = bounds
        reveal.path = end
        layer.mask = reveal

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.done(showing) }
        let open = CABasicAnimation(keyPath: "path")
        open.fromValue = start
        open.toValue = end
        open.duration = 0.85
        open.timingFunction = CAMediaTimingFunction(controlPoints: 0.65, 0, 0.25, 1)
        reveal.add(open, forKey: "open")
        CATransaction.commit()
    }

    private func holePath(centre: CGPoint, radius: CGFloat) -> CGPath {
        let path = UIBezierPath(rect: bounds)
        path.append(UIBezierPath(ovalIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)))
        return path.cgPath
    }

    private func done(_ showing: Int) {
        guard generation == showing else { return }
        isShowing = false
        finishing = false
        isHidden = true
        alpha = 1
        layer.mask = nil
        reveal.removeAllAnimations()
        runMask.removeAllAnimations()
    }

    /// Takes the cover away at once, with a short fade: for when something went wrong and a message follows.
    func hide() {
        guard isShowing else { return }
        let showing = generation
        UIView.animate(withDuration: 0.25, animations: { self.alpha = 0 }) { _ in self.done(showing) }
    }

    // MARK: Drawing helpers

    private static func style(_ shape: CAShapeLayer, path: CGPath, color: UIColor) {
        shape.frame = CGRect(x: 0, y: 0, width: box, height: box)
        shape.path = path
        shape.fillColor = nil
        shape.strokeColor = color.cgColor
        shape.lineWidth = stroke
        shape.lineCap = .round
        shape.lineJoin = .round
    }

    /// The logo's lines, from its 120 × 120 drawing, shrunk to 80 % around the centre.
    private static func path(_ commands: String) -> CGPath {
        let path = UIBezierPath()
        var point = CGPoint.zero
        let scanner = Scanner(string: commands)
        scanner.charactersToBeSkipped = .whitespaces
        while !scanner.isAtEnd {
            guard let letter = scanner.scanCharacter() else { break }
            let value = CGFloat(scanner.scanDouble() ?? 0)
            switch letter {
            case "M":
                let y = CGFloat(scanner.scanDouble() ?? 0)
                point = CGPoint(x: value, y: y)
                path.move(to: point)
            case "H":
                point.x = value
                path.addLine(to: point)
            case "V":
                point.y = value
                path.addLine(to: point)
            default:
                break
            }
        }
        let shrink = CGAffineTransform(translationX: box / 2, y: box / 2).scaledBy(x: 0.8, y: 0.8).translatedBy(x: -box / 2, y: -box / 2)
        path.apply(shrink)
        return path.cgPath
    }

    private static func draw(at time: CFTimeInterval, duration: CFTimeInterval, timing: CAMediaTimingFunction) -> CABasicAnimation {
        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0
        draw.toValue = 1
        draw.beginTime = time
        draw.duration = duration
        draw.timingFunction = timing
        draw.fillMode = .backwards
        return draw
    }

    private static func fade(from: Float, to: Float, at time: CFTimeInterval, duration: CFTimeInterval) -> CABasicAnimation {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = to
        fade.beginTime = time
        fade.duration = duration
        fade.fillMode = .backwards
        return fade
    }

    private static func color(_ hex: UInt32, alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }
}
