import Foundation

class DecisionEngine {

    private var multiAlertActive: [String: Bool] = [:]
    private var multiAlertTimestamps: [String: TimeInterval] = [:]
    private let multiAlertCooldown = AppConfig.multiAlertCooldown
    
    private var labelAlertTimestamps: [String: TimeInterval] = [:]
    private let labelAlertCooldown = AppConfig.labelAlertCooldown

    func process(trackedObjects: [TrackedObject], appMode: AppMode = .walking) -> (alerts: [Alert], spatialObjects: [(label: String, centerX: Float, distance: Float?, risk: RiskLevel)]) {

        var alerts: [Alert] = []
        var spatialObjects: [(label: String, centerX: Float, distance: Float?, risk: RiskLevel)] = []
        let now = Date().timeIntervalSince1970

        for obj in trackedObjects {
            let (risk, direction) = assessRisk(obj)
            obj.currentRiskLevel = risk

            if risk == .critical && !AppConfig.stepObjects.contains(obj.label) {
                let centerX = obj.current.bbox.x + obj.current.bbox.width / 2
                spatialObjects.append((
                    label: obj.label,
                    centerX: centerX,
                    distance: obj.getSmoothedDepth() ?? obj.current.depth,
                    risk: risk
                ))
            }

            if shouldAlert(obj, risk: risk, direction: direction, now: now, appMode: appMode) {
                let alert = buildAlert(obj, risk: risk, direction: direction)
                alerts.append(alert)
                obj.lastAlertTimestamp = now
                obj.lastAlertLevel = risk
            }
        }

        // 다른 label WARNING 이상 2개 이상 → SPECIAL "앞이 복잡합니다"
        let warningLabels = Set(trackedObjects
            .filter { $0.currentRiskLevel == .warning || $0.currentRiskLevel == .critical }
            .map { $0.label })

        if warningLabels.count >= 2 {
            let isActive = multiAlertActive["__complex__"] ?? false
            let lastTime = multiAlertTimestamps["__complex__"] ?? 0
            if !isActive && (now - lastTime > multiAlertCooldown) {
                multiAlertActive["__complex__"] = true
                multiAlertTimestamps["__complex__"] = now
                alerts.removeAll()
                alerts.append(Alert(
                    trackId: -1,
                    label: "__complex__",
                    riskLevel: .special,
                    alertType: .none,
                    distance: nil,
                    timestamp: now,
                    message: "앞이 복잡합니다 천천히 이동하세요",
                    centerX: 0.5
                ))
            }
        } else {
            multiAlertActive["__complex__"] = false
        }

        // 단일 label 다수 → SPECIAL
        let allGroups = Dictionary(
            grouping: trackedObjects.filter { $0.currentRiskLevel != .ignore },
            by: \.label
        )

        for label in multiAlertActive.keys {
            if allGroups[label] == nil {
                multiAlertActive[label] = false
            }
        }

        for (label, objects) in allGroups {
            let count = label == "사람"
                ? objects.filter { $0.approachState() == .approaching }.count
                : objects.count

            if count >= 3 {
                let isActive = multiAlertActive[label] ?? false
                let lastTime = multiAlertTimestamps[label] ?? 0

                if !isActive && (now - lastTime > multiAlertCooldown) {
                    multiAlertActive[label] = true
                    multiAlertTimestamps[label] = now

                    alerts.removeAll { $0.label == label }
                    alerts.append(Alert(
                        trackId: -1,
                        label: label,
                        riskLevel: .special,
                        alertType: .none,
                        distance: nil,
                        timestamp: now,
                        message: buildMessage(label: label, risk: .special, direction: "앞", isMultiple: true),
                        centerX: 0.5
                    ))
                }
            } else {
                multiAlertActive[label] = false
            }
        }

        // TTS는 제일 위험한 것 하나만
        let filteredAlerts = alerts
            .sorted { $0.riskLevel > $1.riskLevel }
            .uniqued(by: \.label)
            .prefix(1)
            .map { $0 }

        return (alerts: filteredAlerts, spatialObjects: spatialObjects)
    }

    private func assessRisk(_ obj: TrackedObject) -> (risk: RiskLevel, direction: String) {

        let smoothedBbox = obj.getSmoothedBbox()
        let area = smoothedBbox.width * smoothedBbox.height

        if area < AppConfig.riskAreaIgnore { return (.ignore, "") }

        // MARK: 계단, 턱, 동적객체는 bbox가 화면 꽉차도 ignore X
        if area > AppConfig.riskAreaMax {
            if AppConfig.dynamicObjects.contains(obj.label) {
                // 동적 객체는 통과
            } else if !AppConfig.stepObjects.contains(obj.label) {
                return (.ignore, "")
            }
        }

        let centerX = smoothedBbox.x + smoothedBbox.width / 2
        let direction: String
        if centerX < 0.35 {
            direction = "왼쪽"
        } else if centerX > 0.65 {
            direction = "오른쪽"
        } else {
            direction = "정면"
        }

        let areaScore = min(3.0, area / AppConfig.areaScoreHigh * 3.0)
        
        let centerY: Float
        if obj.label == "사람" {
            centerY = smoothedBbox.y + smoothedBbox.height  // 하단 기준
        } else {
            centerY = smoothedBbox.y + smoothedBbox.height / 2
        }
        let centerYScore = min(3.0, max(0.0, (centerY - 0.2) / 0.4 * 3.0))
        
        let weights = AppConfig.classWeights[obj.label] ?? (depth: 1.0, area: 1.0, centerY: 1.0)
        let baseScore = (centerYScore * weights.centerY) + (areaScore * weights.area)

        let depthChangeRate = obj.getDepthChangeRate()
        let depthAmplifier: Float
        switch true {
        case depthChangeRate > 0.5:  depthAmplifier = 1.5
        case depthChangeRate > 0.2:  depthAmplifier = 1.3
        case depthChangeRate > 0.0:  depthAmplifier = 1.1
        case depthChangeRate < -0.2: depthAmplifier = 0.7
        default:                      depthAmplifier = 1.0
        }

        let finalScore: Float
        if AppConfig.staticObjects.contains(obj.label) {
            finalScore = baseScore
        } else {
            finalScore = baseScore * depthAmplifier
        }

        let criticalThreshold: Float
        if AppConfig.stepObjects.contains(obj.label) {
            criticalThreshold = AppConfig.scoreCriticalStep
        } else if AppConfig.vehicleObjects.contains(obj.label) {
            criticalThreshold = AppConfig.scoreCriticalVehicle
        } else if AppConfig.staticObjects.contains(obj.label) {
            criticalThreshold = AppConfig.scoreCriticalStatic
        } else {
            criticalThreshold = AppConfig.scoreCritical
        }

        let risk: RiskLevel
        switch true {
        case finalScore >= criticalThreshold:
            risk = .critical
        default:
            var warningConditions = 0
            if centerX >= 0.3 && centerX <= 0.7 { warningConditions += 1 }
            if AppConfig.staticObjects.contains(obj.label) {
                if obj.isAreaGrowing() { warningConditions += 1 }
            } else {
                if obj.approachState() == .approaching { warningConditions += 1 }
                if obj.isAreaGrowing() { warningConditions += 1 }
            }
            risk = warningConditions >= 2 ? .warning : .caution
        }

        return (risk, direction)
    }

    private func buildAlert(_ obj: TrackedObject, risk: RiskLevel, direction: String) -> Alert {
        let centerX = obj.current.bbox.x + obj.current.bbox.width / 2
        return Alert(
            trackId: obj.trackId,
            label: obj.label,
            riskLevel: risk,
            alertType: AppConfig.staticObjects.contains(obj.label) ? .obstacle :
                       AppConfig.dynamicObjects.contains(obj.label) ? .collision : .none,
            distance: obj.getSmoothedDepth() ?? obj.current.depth,
            timestamp: Date().timeIntervalSince1970,
            message: buildMessage(label: obj.label, risk: risk, direction: direction),
            centerX: centerX
        )
    }

    private func buildMessage(label: String, risk: RiskLevel, direction: String, isMultiple: Bool = false) -> String {
        let lastChar = label.last!
        let scalar = lastChar.unicodeScalars.first!.value
        let josa: String = scalar >= 0xAC00 ? ((scalar - 0xAC00) % 28 != 0 ? "이" : "가") : "이"

        if isMultiple {
            switch risk {
            case .special:  return "앞에 \(label)\(josa) 많습니다 천천히 이동하세요"
            case .critical: return "\(label) 위험"
            case .warning:  return "\(label) 주의하세요"
            default:        return ""
            }
        }

        if AppConfig.stepObjects.contains(label) {
            switch risk {
            case .critical: return "\(label) 주의"
            case .warning:  return "앞에 \(label)\(josa) 있습니다"
            default:        return ""
            }
        }

        switch risk {
        case .critical: return "\(direction) \(label) 위험"
        case .special:  return "앞이 복잡합니다 천천히 이동하세요"
        case .warning:  return "\(direction)에 \(label)\(josa) 있습니다"
        case .caution:  return "\(direction)에 \(label)\(josa) 있습니다"
        default: return ""
        }
    }

    private func shouldAlert(_ obj: TrackedObject, risk: RiskLevel, direction: String, now: TimeInterval, appMode: AppMode) -> Bool {
        if risk == .ignore || risk == .caution {
            if risk == .ignore { obj.lastAlertLevel = nil }
            return false
        }
        if multiAlertActive[obj.label] == true { return false }
        if multiAlertActive["__complex__"] == true { return false }
        
        // 정지 모드에서는 한 번만
        if appMode == .stationary {
            if obj.lastAlertLevel != nil { return false }
        }

        // 측면 처리
        if direction != "정면" {
            if AppConfig.dynamicObjects.contains(obj.label) {
                if risk == .caution { return false }
            } else {
                if risk != .critical { return false }
            }
        }

        // 계단/턱 CRITICAL 특수처리
        if AppConfig.stepObjects.contains(obj.label) && risk == .critical {
            if FeedbackManager.shared.isPlayingStepBeep { return false }
            if obj.lastAlertLevel == .critical { return false }
            // label 기반 쿨다운 추가
            let key = "\(obj.label)_critical"
            let lastTime = labelAlertTimestamps[key] ?? 0
            guard now - lastTime > 5.0 else { return false }
            labelAlertTimestamps[key] = now
            return true
        }

        // CRITICAL 3초 쿨다운
        if risk == .critical {
            let key = "\(obj.label)_critical"
            let lastTime = labelAlertTimestamps[key] ?? 0
            guard now - lastTime > 3.0 else { return false }
            labelAlertTimestamps[key] = now
            return true
        }

        if let lastLevel = obj.lastAlertLevel, risk > lastLevel {
            labelAlertTimestamps[obj.label] = now
            return true
        }

        let lastTime = labelAlertTimestamps[obj.label] ?? 0
        guard now - lastTime > labelAlertCooldown else { return false }
        labelAlertTimestamps[obj.label] = now
        return true
    }
}

// MARK: - Helper
extension Array {
    func uniqued<T: Hashable>(by keyPath: KeyPath<Element, T>) -> [Element] {
        var seen = Set<T>()
        return filter { seen.insert($0[keyPath: keyPath]).inserted }
    }
}
