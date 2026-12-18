import AVFoundation
import CoreLocation
import UIKit
import Vision

/// The camera for the editor: speed limit signs, shop fronts and house numbers. It takes one picture, reads the text in
/// it on the phone (Apple's text recognition, nothing is uploaded), and hands Studio the words with where they are in
/// the picture, plus where the phone is and which way it points. Studio decides what they mean and what to change.
final class CameraViewController: UIViewController, AVCapturePhotoCaptureDelegate, CLLocationManagerDelegate {
    enum Mode: String, CaseIterable { case sign, place, house
        var title: String { switch self { case .sign: return "SIGN"; case .place: return "PLACE"; case .house: return "HOUSE NO." } }
        var hint: String {
            switch self {
            case .sign: return "Point at a speed limit sign"
            case .place: return "Point at the shop front: its sign, hours and phone"
            case .house: return "Point at the house numbers along the street"
            }
        }
    }

    /// Called once: with what was read, or nil if the camera was closed.
    var finished: (([String: Any]?) -> Void)?
    private var mode: Mode

    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private var preview: AVCaptureVideoPreviewLayer!
    private let queue = DispatchQueue(label: "wms.camera")
    private let location = CLLocationManager()
    private var lastLocation: CLLocation?
    private var lastHeading: CLHeading?

    private let hintLabel = UILabel()
    private let shutter = UIButton(type: .custom)
    private let modeStack = UIStackView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let frozen = UIImageView()
    private let boxes = CAShapeLayer()

    init(mode: String) {
        self.mode = Mode(rawValue: mode) ?? .sign
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)

        frozen.contentMode = .scaleAspectFill
        frozen.clipsToBounds = true
        frozen.isHidden = true
        view.addSubview(frozen)
        boxes.strokeColor = UIColor(red: 1, green: 0.83, blue: 0.23, alpha: 1).cgColor
        boxes.fillColor = UIColor.clear.cgColor
        boxes.lineWidth = 2.5
        view.layer.addSublayer(boxes)

        let close = UIButton(type: .system)
        close.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)), for: .normal)
        close.tintColor = .white
        close.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        close.layer.cornerRadius = 22
        close.accessibilityLabel = "Close"
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        close.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(close)

        hintLabel.textColor = .white
        hintLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        hintLabel.textAlignment = .center
        hintLabel.numberOfLines = 2
        hintLabel.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        hintLabel.layer.cornerRadius = 16
        hintLabel.clipsToBounds = true
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hintLabel)

        shutter.backgroundColor = .white
        shutter.layer.cornerRadius = 36
        shutter.layer.borderWidth = 5
        shutter.layer.borderColor = UIColor.black.withAlphaComponent(0.25).cgColor
        shutter.accessibilityLabel = "Take the picture"
        shutter.addTarget(self, action: #selector(shoot), for: .touchUpInside)
        shutter.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(shutter)

        modeStack.axis = .horizontal
        modeStack.spacing = 22
        modeStack.translatesAutoresizingMaskIntoConstraints = false
        for one in Mode.allCases {
            let b = UIButton(type: .system)
            b.setTitle(one.title, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 13, weight: .bold)
            b.tag = Mode.allCases.firstIndex(of: one) ?? 0
            b.addTarget(self, action: #selector(pickMode(_:)), for: .touchUpInside)
            modeStack.addArrangedSubview(b)
        }
        view.addSubview(modeStack)

        spinner.color = .white
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)

        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            close.topAnchor.constraint(equalTo: g.topAnchor, constant: 10),
            close.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 14),
            close.widthAnchor.constraint(equalToConstant: 44), close.heightAnchor.constraint(equalToConstant: 44),
            hintLabel.centerYAnchor.constraint(equalTo: close.centerYAnchor),
            hintLabel.leadingAnchor.constraint(equalTo: close.trailingAnchor, constant: 10),
            hintLabel.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -14),
            hintLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 34),
            shutter.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            shutter.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -22),
            shutter.widthAnchor.constraint(equalToConstant: 72), shutter.heightAnchor.constraint(equalToConstant: 72),
            modeStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            modeStack.bottomAnchor.constraint(equalTo: shutter.topAnchor, constant: -18),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        showMode()

        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.headingFilter = 2
        location.requestWhenInUseAuthorization()
        location.startUpdatingLocation()
        if CLLocationManager.headingAvailable() { location.startUpdatingHeading() }

        AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            DispatchQueue.main.async {
                guard let self else { return }
                if allowed { self.startCamera() } else { self.fail("The camera is off for WME Studio. Turn it on in the iPhone’s Settings › WME Studio.") }
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview.frame = view.bounds
        frozen.frame = view.bounds
        boxes.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        queue.async { [session] in session.stopRunning() }
        location.stopUpdatingLocation()
        location.stopUpdatingHeading()
    }

    private func startCamera() {
        queue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device), self.session.canAddInput(input), self.session.canAddOutput(self.photoOutput) else {
                self.session.commitConfiguration()
                DispatchQueue.main.async { self.fail("This iPhone’s camera couldn’t be opened.") }
                return
            }
            self.session.addInput(input)
            self.session.addOutput(self.photoOutput)
            self.session.commitConfiguration()
            self.session.startRunning()
        }
    }

    private func showMode() {
        hintLabel.text = "  \(mode.hint)  "
        for case let b as UIButton in modeStack.arrangedSubviews {
            let on = b.tag == Mode.allCases.firstIndex(of: mode)
            b.setTitleColor(on ? UIColor(red: 1, green: 0.83, blue: 0.23, alpha: 1) : UIColor.white.withAlphaComponent(0.65), for: .normal)
        }
    }

    @objc private func pickMode(_ sender: UIButton) {
        mode = Mode.allCases[sender.tag]
        showMode()
    }

    @objc private func closeTapped() { finish(nil) }

    @objc private func shoot() {
        guard session.isRunning else { return }
        shutter.isEnabled = false
        spinner.startAnimating()
        let settings = AVCapturePhotoSettings()
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation(), let image = UIImage(data: data), let cg = image.cgImage else {
            DispatchQueue.main.async { self.spinner.stopAnimating(); self.shutter.isEnabled = true }
            return
        }
        DispatchQueue.main.async {
            self.frozen.image = image
            self.frozen.isHidden = false
        }
        read(cg, orientation: CGImagePropertyOrientation(image.imageOrientation), size: image.size)
    }

    /// Reads every line of text in the picture.
    private func read(_ image: CGImage, orientation: CGImagePropertyOrientation, size: CGSize) {
        let request = VNRecognizeTextRequest { [weak self] request, _ in
            guard let self else { return }
            let found = (request.results as? [VNRecognizedTextObservation] ?? []).compactMap { obs -> [String: Any]? in
                guard let best = obs.topCandidates(1).first else { return nil }
                let b = obs.boundingBox   // 0…1, from the bottom left
                return ["text": best.string, "confidence": Double(best.confidence),
                        "box": [Double(b.minX), Double(1 - b.maxY), Double(b.width), Double(b.height)]]
            }
            DispatchQueue.main.async { self.show(found, size: size) }
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = mode == .place
        if #available(iOS 16.0, *) { request.automaticallyDetectsLanguage = true }
        request.minimumTextHeight = mode == .place ? 0.012 : 0.02
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        DispatchQueue.global(qos: .userInitiated).async { try? handler.perform([request]) }
    }

    /// Draws a box round what was read, for a moment, then hands it to Studio.
    private func show(_ found: [[String: Any]], size: CGSize) {
        spinner.stopAnimating()
        let path = UIBezierPath()
        let view = self.view.bounds
        // The picture fills the screen (cropped at the sides or top): work out where its boxes land.
        let scale = max(view.width / size.width, view.height / size.height)
        let shown = CGSize(width: size.width * scale, height: size.height * scale)
        let origin = CGPoint(x: (view.width - shown.width) / 2, y: (view.height - shown.height) / 2)
        for one in found {
            guard let b = one["box"] as? [Double], b.count == 4 else { continue }
            let rect = CGRect(x: origin.x + b[0] * shown.width, y: origin.y + b[1] * shown.height, width: b[2] * shown.width, height: b[3] * shown.height).insetBy(dx: -4, dy: -4)
            path.append(UIBezierPath(roundedRect: rect, cornerRadius: 8))
        }
        boxes.path = path.cgPath
        if found.isEmpty {
            hintLabel.text = "  No text in the picture. Try a little closer.  "
            frozen.isHidden = true
            boxes.path = nil
            shutter.isEnabled = true
            return
        }
        var result: [String: Any] = ["mode": mode.rawValue, "lines": found, "width": Double(size.width), "height": Double(size.height), "at": Date().timeIntervalSince1970 * 1000]
        if let l = lastLocation {
            result["lat"] = l.coordinate.latitude; result["lon"] = l.coordinate.longitude; result["accuracy"] = l.horizontalAccuracy
            if l.course >= 0 { result["course"] = l.course }
        }
        if let h = lastHeading { result["heading"] = h.trueHeading >= 0 ? h.trueHeading : h.magneticHeading }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.finish(result) }
    }

    private func fail(_ text: String) {
        hintLabel.text = "  \(text)  "
        shutter.isEnabled = false
    }

    private func finish(_ result: [String: Any]?) {
        let done = finished
        finished = nil
        dismiss(animated: true) { done?(result) }
    }

    // MARK: CLLocationManagerDelegate

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) { lastLocation = locations.last }
    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) { lastHeading = newHeading }
}

private extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
