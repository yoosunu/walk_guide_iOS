import UIKit
import AVFoundation
import CoreMotion

struct InferenceStats {
    var hardwareName: String = "NE"
    var depthHardwareName: String = "C/G"
    var inferenceMs: Int64 = 0
    var inferenceOnlyMs: Int64 = 0
    var fps: Float = 0
    var depthMs: Int64 = 0
    var depthOnlyMs: Int64 = 0
}

class ViewController: UIViewController {

    // MARK: - 컴포넌트
    private let inferenceEngine = YoloInferenceEngine()
    private let depthEngine: DepthInferenceEngine? = AppConfig.useDepth ? DepthInferenceEngine() : nil
    private let decisionEngine = DecisionEngine()
    private var cameraManager: CameraManager?

    // MARK: - 모션
    private let motionManager = CMMotionManager()
    private var appMode: AppMode = .walking
    private var lastMotionTime: TimeInterval = 0

    // MARK: - 상태
    private var detections: [Detection] = []
    private var currentAlerts: [Alert] = []
    private var inferenceStats = InferenceStats()
    private var lastInferenceTime: TimeInterval = 0
    private var logMessages: [String] = []

    // MARK: - UI
    private let previewLayer = AVCaptureVideoPreviewLayer()
    private let overlayView = UIView()
    private let modeLabel = UILabel()
    private let riskLabel = UILabel()
    private let yoloStatsLabel = UILabel()
    private let depthStatsLabel = UILabel()
    private let logTextView = UITextView()
    private let fakeButton = UIButton(type: .system)
    
    private var _topRiskLevel: RiskLevel = .ignore
    private var topRiskLevel: RiskLevel {
        get { _topRiskLevel }
        set {
            if newValue < _topRiskLevel {
                // 위험도 내려갈 때 딜레이
                let delay: TimeInterval = _topRiskLevel == .special ? 1.0 : 0.6
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    self._topRiskLevel = newValue
                    self.updateRiskLabel()
                }
            } else {
                // 위험도 올라갈 때 즉시
                _topRiskLevel = newValue
            }
        }
    }
    
    private var riskLabelTimer: Timer?

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        setupMotion()
        checkPermissionAndStart()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer.frame = overlayView.bounds
    }

    // MARK: - UI 세팅
    private func setupUI() {
        view.backgroundColor = .black

        overlayView.translatesAutoresizingMaskIntoConstraints = false
        overlayView.layer.cornerRadius = 20
        overlayView.clipsToBounds = true
        view.addSubview(overlayView)

        previewLayer.videoGravity = .resizeAspectFill
        overlayView.layer.addSublayer(previewLayer)

        let drawView = BBoxOverlayView()
        drawView.translatesAutoresizingMaskIntoConstraints = false
        drawView.backgroundColor = .clear
        drawView.tag = 100
        overlayView.addSubview(drawView)

        modeLabel.translatesAutoresizingMaskIntoConstraints = false
        modeLabel.text = "Mode: WALKING"
        modeLabel.textColor = .white
        modeLabel.font = .boldSystemFont(ofSize: 14)
        modeLabel.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        modeLabel.layer.cornerRadius = 6
        modeLabel.clipsToBounds = true
        overlayView.addSubview(modeLabel)

        riskLabel.translatesAutoresizingMaskIntoConstraints = false
        riskLabel.text = "Risk: IGNORE"
        riskLabel.textColor = .white
        riskLabel.font = .boldSystemFont(ofSize: 14)
        riskLabel.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        riskLabel.layer.cornerRadius = 6
        riskLabel.clipsToBounds = true
        overlayView.addSubview(riskLabel)

        yoloStatsLabel.translatesAutoresizingMaskIntoConstraints = false
        yoloStatsLabel.numberOfLines = 0
        yoloStatsLabel.textColor = .yellow
        yoloStatsLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        yoloStatsLabel.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        yoloStatsLabel.layer.cornerRadius = 8
        yoloStatsLabel.clipsToBounds = true
        overlayView.addSubview(yoloStatsLabel)

        depthStatsLabel.translatesAutoresizingMaskIntoConstraints = false
        depthStatsLabel.numberOfLines = 0
        depthStatsLabel.textColor = .yellow
        depthStatsLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        depthStatsLabel.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        depthStatsLabel.layer.cornerRadius = 8
        depthStatsLabel.clipsToBounds = true
        depthStatsLabel.isHidden = !AppConfig.useDepth
        overlayView.addSubview(depthStatsLabel)

        logTextView.translatesAutoresizingMaskIntoConstraints = false
        logTextView.backgroundColor = UIColor.black.withAlphaComponent(0.9)
        logTextView.textColor = .green
        logTextView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        logTextView.isEditable = false
        logTextView.layer.cornerRadius = 8
        view.addSubview(logTextView)

        fakeButton.translatesAutoresizingMaskIntoConstraints = false
        fakeButton.setTitle("🚗 시나리오", for: .normal)
        fakeButton.backgroundColor = UIColor.red.withAlphaComponent(0.8)
        fakeButton.setTitleColor(.white, for: .normal)
        fakeButton.layer.cornerRadius = 8
        fakeButton.addTarget(self, action: #selector(startFakeScenario), for: .touchUpInside)
        fakeButton.isHidden = !AppConfig.useFakeDetect
        overlayView.addSubview(fakeButton)

        NSLayoutConstraint.activate([
            overlayView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            overlayView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            overlayView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            overlayView.bottomAnchor.constraint(equalTo: logTextView.topAnchor, constant: -8),

            drawView.topAnchor.constraint(equalTo: overlayView.topAnchor),
            drawView.leadingAnchor.constraint(equalTo: overlayView.leadingAnchor),
            drawView.trailingAnchor.constraint(equalTo: overlayView.trailingAnchor),
            drawView.bottomAnchor.constraint(equalTo: overlayView.bottomAnchor),

            modeLabel.topAnchor.constraint(equalTo: overlayView.topAnchor, constant: 16),
            modeLabel.leadingAnchor.constraint(equalTo: overlayView.leadingAnchor, constant: 16),

            riskLabel.topAnchor.constraint(equalTo: overlayView.topAnchor, constant: 16),
            riskLabel.trailingAnchor.constraint(equalTo: overlayView.trailingAnchor, constant: -16),

            yoloStatsLabel.bottomAnchor.constraint(equalTo: overlayView.bottomAnchor, constant: -12),
            yoloStatsLabel.trailingAnchor.constraint(equalTo: overlayView.trailingAnchor, constant: -120),

            depthStatsLabel.bottomAnchor.constraint(equalTo: overlayView.bottomAnchor, constant: -12),
            depthStatsLabel.trailingAnchor.constraint(equalTo: overlayView.trailingAnchor, constant: -12),

            fakeButton.bottomAnchor.constraint(equalTo: overlayView.bottomAnchor, constant: -12),
            fakeButton.leadingAnchor.constraint(equalTo: overlayView.leadingAnchor, constant: 12),
            fakeButton.widthAnchor.constraint(equalToConstant: 100),
            fakeButton.heightAnchor.constraint(equalToConstant: 36),

            logTextView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            logTextView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            logTextView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            logTextView.heightAnchor.constraint(equalToConstant: 100)
        ])
    }

    // MARK: - 페이크 시나리오
    @objc private func startFakeScenario() {
        inferenceEngine.startFakeScenario()
    }

    // MARK: - 모션 감지
    private func setupMotion() {
        guard !AppConfig.useFakeMode else { return }
        guard motionManager.isDeviceMotionAvailable else { return }

        motionManager.deviceMotionUpdateInterval = 0.2
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self = self, let data = data else { return }

            let x = data.userAcceleration.x
            let y = data.userAcceleration.y
            let z = data.userAcceleration.z
            let magnitude = sqrt(x*x + y*y + z*z)

            let now = Date().timeIntervalSince1970

            if magnitude > Double(AppConfig.motionThreshold) {
                // 움직임 감지 → 즉시 walking
                self.appMode = .walking
                self.lastMotionTime = now
                self.cameraManager?.appMode = .walking
            } else if now - self.lastMotionTime > AppConfig.stationaryTimeoutMs {
                // 오래 안 움직임 → stationary
                self.appMode = .stationary
                self.cameraManager?.appMode = .stationary
            }
            self.updateModeLabel()
        }
    }

    // MARK: - 권한 + 카메라 시작
    private func checkPermissionAndStart() {
        if PermissionHandler.hasCameraPermission() {
            startCamera()
        } else {
            PermissionHandler.requestCameraPermission(
                onGranted: { [weak self] in self?.startCamera() },
                onDenied: { print("[CAMERA] 권한 거부됨") }
            )
        }
    }

    private func startCamera() {
        cameraManager = CameraManager(
            inferenceEngine: inferenceEngine,
            depthEngine: depthEngine,
            onDetectionResult: { [weak self] trackedObjects in
                self?.handleDetectionResult(trackedObjects)
            }
        )
        cameraManager?.onSessionStarted = {
            DispatchQueue.main.async {
                _ = FeedbackManager.shared
            }
        }
        cameraManager?.start(previewLayer: previewLayer)
    }

    // MARK: - 추론 결과 처리
    private func handleDetectionResult(_ trackedObjects: [TrackedObject]) {
        let now = Date().timeIntervalSince1970
        let fps = lastInferenceTime > 0 ? Float(1.0 / (now - lastInferenceTime)) : 0
        lastInferenceTime = now

        let result = decisionEngine.process(trackedObjects: trackedObjects, appMode: appMode)
        let alerts = result.alerts
        let spatialObjects = result.spatialObjects

        alerts.forEach { alert in
            if AppConfig.stepObjects.contains(alert.label) && alert.riskLevel == .critical {
                FeedbackManager.shared.speak(alert.message, force: true)
                FeedbackManager.shared.playStepBeep()
            } else {
                FeedbackManager.shared.speak(alert.message, force: alert.riskLevel == .critical)
                if alert.riskLevel == .critical {
                    FeedbackManager.shared.triggerHaptic()
                }
            }
        }

        if spatialObjects.isEmpty {
            FeedbackManager.shared.stopSpatialBeep()
        } else {
            FeedbackManager.shared.startSpatialBeep(objects: spatialObjects)
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.detections = trackedObjects
                .filter { $0.currentRiskLevel != .ignore }
                .map { $0.current }
            self.currentAlerts = alerts
            let objTopRisk = trackedObjects.map { $0.currentRiskLevel }.max() ?? .ignore
            let alertTopRisk = alerts.map { $0.riskLevel }.max() ?? .ignore
            let newTopRisk = max(objTopRisk, alertTopRisk)

            if newTopRisk == .special {
                self.topRiskLevel = .special
                self.updateRiskLabel()
                self.riskLabelTimer?.invalidate()
                self.riskLabelTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
                    guard let self = self else { return }
                    self.topRiskLevel = objTopRisk
                    self.updateRiskLabel()
                }
                            } else {
                self.topRiskLevel = newTopRisk
            }
            
            self.inferenceStats = InferenceStats(
                hardwareName: self.inferenceEngine.getCurrentHardwareName(),
                depthHardwareName: self.depthEngine?.getCurrentHardwareName() ?? "N/A",
                inferenceMs: self.inferenceEngine.lastInferenceMs,
                inferenceOnlyMs: self.inferenceEngine.lastInferenceOnlyMs,
                fps: fps,
                depthMs: self.depthEngine?.lastInferenceMs ?? 0,
                depthOnlyMs: self.depthEngine?.lastInferenceOnlyMs ?? 0
            )
            self.updateUI()
        }
    }

    // MARK: - UI 업데이트
    private func updateUI() {
        updateModeLabel()
        updateRiskLabel()
        updateStatsLabels()
        updateLog()
        updateBBoxOverlay()
    }

    private func updateModeLabel() {
        modeLabel.text = "  Mode: \(appMode == .walking ? "WALKING" : "STATIONARY")  "
    }

    private func updateRiskLabel() {
        switch topRiskLevel {
        case .critical:
            riskLabel.textColor = .red
            riskLabel.text = "  Risk: CRITICAL  "
        case .special:
            riskLabel.textColor = UIColor(red: 0.5, green: 0, blue: 0.5, alpha: 1)
            riskLabel.text = "  Risk: SPECIAL  "
        case .warning:
            riskLabel.textColor = UIColor(red: 1, green: 0.4, blue: 0, alpha: 1)
            riskLabel.text = "  Risk: WARNING  "
        case .caution:
            riskLabel.textColor = .yellow
            riskLabel.text = "  Risk: CAUTION  "
        default:
            riskLabel.textColor = .white
            riskLabel.text = "  Risk: IGNORE  "
        }
    }

    private func updateStatsLabels() {
        yoloStatsLabel.text = "  YOLO\n  \(inferenceStats.hardwareName)\n  \(inferenceStats.inferenceOnlyMs)ms\n  total:\(inferenceStats.inferenceMs)ms\n  \(String(format: "%.1f", inferenceStats.fps))fps  "

        if AppConfig.useDepth {
            let depthFps = inferenceStats.depthMs > 0 ? String(format: "%.1f", 1000.0 / Float(inferenceStats.depthMs)) : "0.0"
            depthStatsLabel.text = "  Depth\n  \(inferenceStats.depthHardwareName)\n  \(inferenceStats.depthOnlyMs)ms\n  total:\(inferenceStats.depthMs)ms\n  \(depthFps)fps  "
        }
    }

    private func updateLog() {
        let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        let entry: String
        if AppConfig.debugLog {
            guard !detections.isEmpty else { return }
            entry = "[\(time)] \(detections.map { "\($0.label)(\(String(format: "%.2f", $0.confidence))) #\($0.trackId)" })"
        } else {
            guard !currentAlerts.isEmpty else { return }
            entry = "[\(time)] \(currentAlerts.map { "\($0.message) #\($0.trackId)" })"
        }
        logMessages.append(entry)
        if logMessages.count > 100 { logMessages.removeFirst() }
        logTextView.text = logMessages.joined(separator: "\n")
        logTextView.scrollRangeToVisible(NSRange(location: logTextView.text.count - 1, length: 1))
    }

    private func updateBBoxOverlay() {
        guard let drawView = overlayView.viewWithTag(100) as? BBoxOverlayView else { return }
        drawView.detections = detections
        drawView.alerts = currentAlerts
        drawView.setNeedsDisplay()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        cameraManager?.stop()
        motionManager.stopAccelerometerUpdates()
        FeedbackManager.shared.shutdown()
    }
}

// MARK: - BBox 오버레이 뷰
class BBoxOverlayView: UIView {

    var detections: [Detection] = []
    var alerts: [Alert] = []

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }

        for detection in detections {
            let left   = CGFloat(detection.bbox.x) * bounds.width
            let top    = CGFloat(detection.bbox.y) * bounds.height
            let width  = CGFloat(detection.bbox.width) * bounds.width
            let height = CGFloat(detection.bbox.height) * bounds.height
            let bboxRect = CGRect(x: left, y: top, width: width, height: height)

            let alertForThis = alerts.first { $0.trackId == detection.trackId }

            // 내부 채우기 - CRITICAL만
            if alertForThis?.riskLevel == .critical {
                ctx.setFillColor(UIColor.red.withAlphaComponent(0.3).cgColor)
                ctx.fill(bboxRect)
            }

            // 테두리 색상
            let bboxColor: UIColor
            switch alertForThis?.riskLevel {
            case .critical: bboxColor = .red
            case .warning:  bboxColor = UIColor(red: 1, green: 0.4, blue: 0, alpha: 1)
            default:
                if AppConfig.stepObjects.contains(detection.label) {
                    bboxColor = .cyan
                } else if AppConfig.staticObjects.contains(detection.label) {
                    bboxColor = .green
                } else {
                    bboxColor = .yellow
                }
            }

            ctx.setStrokeColor(bboxColor.cgColor)
            ctx.setLineWidth(3)
            ctx.stroke(bboxRect)

            var labelText = "\(detection.label) \(String(format: "%.2f", detection.confidence)) #\(detection.trackId)"
            if let depth = detection.depth, AppConfig.useDepth {
                labelText += " \(String(format: "%.1f", depth))m"
            }

            let attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: UIColor.white,
                .font: UIFont.boldSystemFont(ofSize: 13),
                .backgroundColor: UIColor.black.withAlphaComponent(0.5)
            ]
            let textY = top > 20 ? top - 20 : top + height + 4
            labelText.draw(at: CGPoint(x: left, y: textY), withAttributes: attrs)
        }
    }
}
