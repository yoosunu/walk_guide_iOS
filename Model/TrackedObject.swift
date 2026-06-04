import Foundation

class TrackedObject {
    let trackId: Int
    let label: String

    var current: Detection
    var previous: Detection?

    var frameCount: Int = 1

    var lastAlertTimestamp: TimeInterval = 0
    var lastAlertLevel: RiskLevel?
    var currentRiskLevel: RiskLevel = .ignore

    private var depthHistory: [Float] = []
    private var areaHistory: [Float] = []
    private var bboxHistory: [BBox] = []
    private let historySize = 5

    init(trackId: Int, label: String, current: Detection) {
        self.trackId = trackId
        self.label = label
        self.current = current
        bboxHistory.append(current.originalBbox)
    }

    func update(newDetection: Detection) {
        previous = current
        current = newDetection
        frameCount += 1

        // depth history
        if let depth = newDetection.depth {
            depthHistory.append(depth)
            if depthHistory.count > historySize {
                depthHistory.removeFirst()
            }
        }

        // area history
        let area = newDetection.originalBbox.width * newDetection.originalBbox.height
        areaHistory.append(area)
        if areaHistory.count > historySize {
            areaHistory.removeFirst()
        }

        // bbox history
        bboxHistory.append(newDetection.originalBbox)
        if bboxHistory.count > historySize {
            bboxHistory.removeFirst()
        }
    }

    // MARK: - Smoothed values

    func getSmoothedDepth() -> Float? {
        guard !depthHistory.isEmpty else { return nil }
        return depthHistory.reduce(0, +) / Float(depthHistory.count)
    }

    func getSmoothedArea() -> Float {
        guard !areaHistory.isEmpty else { return 0 }
        return areaHistory.reduce(0, +) / Float(areaHistory.count)
    }

    // bbox 스무딩 - 5프레임 평균
    func getSmoothedBbox() -> BBox {
        guard !bboxHistory.isEmpty else { return current.originalBbox }
        let count = Float(bboxHistory.count)
        let x = bboxHistory.map { $0.x }.reduce(0, +) / count
        let y = bboxHistory.map { $0.y }.reduce(0, +) / count
        let w = bboxHistory.map { $0.width }.reduce(0, +) / count
        let h = bboxHistory.map { $0.height }.reduce(0, +) / count
        return BBox(x: x, y: y, width: w, height: h)
    }

    // depth 변화율 (m/frame) - 증폭기 계산용
    func getDepthChangeRate() -> Float {
        guard depthHistory.count >= 3 else { return 0 }
        let recent = depthHistory.suffix(2).reduce(0, +) / 2
        let older = depthHistory.prefix(depthHistory.count - 1).reduce(0, +) / Float(depthHistory.count - 1)
        return older - recent  // 양수 = 가까워짐, 음수 = 멀어짐
    }

    // MARK: - Approach state
    func approachState() -> ApproachState {
        let areaGrowing: Bool
        if areaHistory.count >= 3 {
            let recent = areaHistory.suffix(3)
            let older = areaHistory.prefix(areaHistory.count - 2)
            let recentAvg = recent.reduce(0, +) / Float(recent.count)
            let olderAvg = older.reduce(0, +) / Float(older.count)
            let growthRate = (recentAvg - olderAvg) / max(olderAvg, 0.001)
            areaGrowing = growthRate > 0.05
        } else {
            areaGrowing = false
        }

        let depthDecreasing = getDepthChangeRate() > AppConfig.approachingThreshold / Float(historySize)

        if areaGrowing && depthDecreasing {
            return .approaching
        } else if areaGrowing || depthDecreasing {
            return .approaching
        } else if areaHistory.count >= 3 {
            let recent = areaHistory.suffix(3).reduce(0, +) / 3
            let older = areaHistory.prefix(areaHistory.count - 2).reduce(0, +) / Float(areaHistory.count - 2)
            if (older - recent) / max(older, 0.001) > 0.05 {
                return .receding
            }
        }
        return .stationary
    }

    func isApproaching() -> Bool {
        return approachState() == .approaching
    }

    func isStable(threshold: Int = AppConfig.stableFrameThreshold) -> Bool {
        return frameCount >= threshold
    }
    
    func isAreaGrowing() -> Bool {
        guard areaHistory.count >= 3 else { return false }
        let recent = areaHistory.suffix(2).reduce(0, +) / 2
        let older = areaHistory.prefix(areaHistory.count - 2).reduce(0, +) / Float(areaHistory.count - 2)
        return recent > older * 1.05
    }
}

enum ApproachState {
    case approaching
    case stationary
    case receding
}
