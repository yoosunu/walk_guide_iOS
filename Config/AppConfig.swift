import Foundation

enum AppConfig {

    // MARK: - Debug
    static let useFakeDetect = false
    static let useFakeMode = false
    static let useDepth = true
    static let debugLog = false

    // MARK: - 추론 설정
    static let inferenceIntervalWalking = 1
    static let inferenceIntervalStationary = 5
    static let depthInterval = 4
    static let depthIntervalStationary = 8

    // MARK: - Tracker
    static let iouThreshold: Float = 0.0001
    static let trackerMaxMissed = 2
    static let stableFrameThreshold = 5

    // MARK: - 위험도 점수 임계값 (depth 기반, DAV2 미터값)
    static let depthScoreHigh: Float   = 2.0   // 3점
    static let depthScoreMid: Float    = 3.5   // 2점
    static let depthScoreLow: Float    = 5.5   // 1점

    // MARK: - 위험도 점수 임계값 (bbox 면적 기반)
    static let areaScoreHigh: Float    = 0.40  // 3점
    static let areaScoreMid: Float     = 0.15  // 2점
    static let areaScoreLow: Float     = 0.05  // 1점

    // MARK: - 위험도 점수 임계값 (centerY 기반)
    static let centerYScoreHigh: Float = 0.55  // 3점
    static let centerYScoreMid: Float  = 0.45  // 2점
    static let centerYScoreLow: Float  = 0.35  // 1점

    // MARK: - 위험도 총점 기준
    static let scoreCritical: Float = 4.2
    static let scoreCriticalStatic: Float = 3.3 // 정적 객체 heuristic
    static let scoreCriticalVehicle: Float = 3.5  // 차/버스/트럭 - 일찍 감지
    static let scoreCriticalStep: Float = 4.8   // 턱 - bbox 얇아서 완화

    // MARK: - 접근 승수
    static let approachingMultiplier: Float  = 1.2
    static let stationaryMultiplier: Float   = 1.0
    static let recedingMultiplier: Float     = 0.7
    static let approachingThreshold: Float   = 1.0  // 1.0m 이상 변화시 접근

    // MARK: - 클래스별 가중치 (depth, area, centerY 순서)
    static let classWeights: [String: (depth: Float, area: Float, centerY: Float)] = [
        "차":     (1.7, 1.2, 0.8),
        "킥보드": (1.5, 1.0, 1.0),
        "사람":   (1.0, 1.0, 1.2),
        "자전거": (1.5, 1.0, 1.0),
        "계단":   (1.0, 1.0, 1.2),
        "턱":     (1.0, 1.0, 1.2),
        "구멍":   (1.0, 1.0, 1.5),
        "볼라드": (1.0, 1.2, 1.0),
        "기둥":   (1.0, 1.5, 1.0),
    ]

    // MARK: - 면적 필터
    static let riskAreaIgnore: Float = 0.0040
//    static let riskAreaIgnore: Float = 0.0065
    static let riskAreaMax: Float = 0.7 // 꽉 채우는 bbox는 노이즈로 판단

    // MARK: - 모델 파일
    static let modelFileYolo = "best_new_26"
//    static let modelFileYolo = "yolo26s-best"
//    static let modelFileYolo = "yolo26m-best"
//    static let modelFileYolo = "yolo26l-best"
//    static let modelFileYolo = "yolo26x-best"
    
    static let modelFileDepth = "depth_fp16_v3"
    
    // keys for yolo

    static let modelOutputKey = "var_1441" // nano
//    static let modelOutputKey = "var_1445" // s
//    static let modelOutputKey = "var_1556" // m
//    static let modelOutputKey = "var_2187" // l
//    static let modelOutputKey = "var_2187" // x
    

    // MARK: - 클래스
    static let classNames = [
        "자전거", "볼라드", "차", "턱", "구멍", "킥보드", "사람", "기둥", "계단"
    ]

    static let staticObjects: Set<String>  = ["구멍", "볼라드", "기둥"]
    static let stepObjects: [String] = ["계단", "턱"]
    static let dynamicObjects: Set<String> = ["사람", "킥보드", "자전거"]
    static let vehicleObjects = ["차"]

    // MARK: - 클래스별 threshold
    static let staticClassThreshold: [String: Float] = [
        "계단":   0.85,
        "턱":     0.72,
        "구멍":   0.70,
        "기둥":   0.70,
        "볼라드": 0.80,
    ]

    static let dynamicClassThreshold: [String: Float] = [
        "킥보드": 0.75,
        "사람":   0.55,
        "자전거": 0.75,
        "차":     0.75,
    ]

    static let confidenceThreshold: Float = 0.5

    // MARK: - input size
    static let inputSize = 640
    static let depthInputSize = 518

    // MARK: - 모드 전환
    static let stationaryTimeoutMs: TimeInterval = 8.0  // 8초 안 움직이면 정지

    // MARK: - 모션 감지
    static let motionThreshold: Float = 0.25  // userAcceleration 기준
    
    // MARK: - 알림 쿨다운
    static let labelAlertCooldown: TimeInterval = 7.0
    static let criticalAlertCooldown: TimeInterval = 3.0
    static let stepAlertCooldown: TimeInterval = 7.0
    static let multiAlertCooldown: TimeInterval = 10.0
}
