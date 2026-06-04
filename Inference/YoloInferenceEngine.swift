import Foundation
import CoreML
import Vision

class YoloInferenceEngine {

    private var model: MLModel?
    private var isModelLoaded = false
    var lastInferenceMs: Int64 = 0        // total
    var lastInferenceOnlyMs: Int64 = 0

    private let tracker = IouTracker()
    
    private var fakeTrackedObject: TrackedObject?
    private var fakeTrackedObject2: TrackedObject?
    private var lastProcessedFrame = -1
    private var fakeScenarioTimer: Timer?
    private var fakeFrame = 0

    init() {
        loadModel()
    }

    private func loadModel() {
        guard let modelURL = Bundle.main.url(forResource: AppConfig.modelFileYolo, withExtension: "mlmodelc") else {
            print("[INFERENCE] 모델 파일 없음: \(AppConfig.modelFileYolo)")
            return
        }
        do {
            let config = MLModelConfiguration()
            config.computeUnits = .all // Neural Engine 자동 활용
//            config.computeUnits = .cpuOnly
//            config.computeUnits = .cpuAndGPU
            model = try MLModel(contentsOf: modelURL, configuration: config)
            isModelLoaded = true
            print("[INFERENCE] 모델 로드 성공")
        } catch {
            print("[INFERENCE] 모델 로드 실패: \(error)")
        }
    }

    func getCurrentHardwareName() -> String {
        return "NE"
    }

    func detect(pixelBuffer: CVPixelBuffer) -> [TrackedObject] {
        if AppConfig.useFakeDetect { return fakeDetect() }
        guard isModelLoaded else { return [] }
        return realDetect(pixelBuffer: pixelBuffer)
    }

    private func realDetect(pixelBuffer: CVPixelBuffer) -> [TrackedObject] {
        guard let model = model else { return [] }

        let totalStart = Date().timeIntervalSince1970

        do {
            // 전처리
            let input = try ImagePreprocessor.process(pixelBuffer: pixelBuffer)

            // 추론
            let inferenceStart = Date().timeIntervalSince1970
            let output = try model.prediction(from: input)
            let inferenceEnd = Date().timeIntervalSince1970

            // 후처리
            let result = parseOutput(output: output)
            let totalEnd = Date().timeIntervalSince1970

            lastInferenceOnlyMs = Int64((inferenceEnd - inferenceStart) * 1000)
            lastInferenceMs = Int64((totalEnd - totalStart) * 1000)
            
//            print("[PERF] Neural Engine inference=\(Int((inferenceEnd-inferenceStart)*1000))ms total=\(lastInferenceMs)ms")

            return tracker.update(detections: result)

        } catch {
            print("[INFERENCE] 추론 실패: \(error)")
            return []
        }
    }

    private func parseOutput(output: MLFeatureProvider) -> [Detection] {
        // Core ML 출력 읽기
        guard let multiArray = output.featureValue(for: AppConfig.modelOutputKey)?.multiArrayValue else {
            print("[PARSE] 출력 없음")
            return []
        }

        let numDetections = multiArray.shape[1].intValue
        var detections: [Detection] = []

        for i in 0 ..< numDetections {
            let x1   = multiArray[[0, i as NSNumber, 0]].floatValue
            let y1   = multiArray[[0, i as NSNumber, 1]].floatValue
            let x2   = multiArray[[0, i as NSNumber, 2]].floatValue
            let y2   = multiArray[[0, i as NSNumber, 3]].floatValue
            let conf = multiArray[[0, i as NSNumber, 4]].floatValue
            let classId = Int(multiArray[[0, i as NSNumber, 5]].floatValue.rounded())

            guard classId >= 0 && classId < AppConfig.classNames.count else { continue }
            let label = AppConfig.classNames[classId]

            let threshold = AppConfig.staticClassThreshold[label]
                ?? AppConfig.dynamicClassThreshold[label]
                ?? AppConfig.confidenceThreshold
            guard conf >= threshold else { continue }

            let area = (x2 - x1) * (y2 - y1)
            guard area >= 0.001 else { continue }

            let isPixelCoord = x1 > 1.0 || x2 > 1.0 || y2 > 1.0

            let originalBbox: BBox
            if isPixelCoord {
                let size = Float(AppConfig.inputSize)
                originalBbox = BBox(
                    x: (x1 / size).clamped(to: 0...1),
                    y: (y1 / size).clamped(to: 0...1),
                    width: ((x2 - x1) / size).clamped(to: 0...1),
                    height: ((y2 - y1) / size).clamped(to: 0...1)
                )
            } else {
                originalBbox = BBox(
                    x: x1.clamped(to: 0...1),
                    y: y1.clamped(to: 0...1),
                    width: (x2 - x1).clamped(to: 0...1),
                    height: (y2 - y1).clamped(to: 0...1)
                )
            }

            let correctedBbox = originalBbox

            detections.append(Detection(
                label: label,
                confidence: conf,
                bbox: correctedBbox,
                originalBbox: originalBbox,
                timestamp: Date().timeIntervalSince1970,
                trackId: -1
            ))
        }

        return applyNMS(detections: detections, iouThreshold: 0.5)
    }

    private func applyNMS(detections: [Detection], iouThreshold: Float) -> [Detection] {
        let sorted = detections.sorted { $0.confidence > $1.confidence }
        var suppressed = [Bool](repeating: false, count: sorted.count)
        var result: [Detection] = []

        for i in 0 ..< sorted.count {
            if suppressed[i] { continue }
            result.append(sorted[i])
            for j in (i+1) ..< sorted.count {
                if suppressed[j] { continue }
                if sorted[i].label != sorted[j].label { continue }
                if computeIou(a: sorted[i].originalBbox, b: sorted[j].originalBbox) > iouThreshold {
                    suppressed[j] = true
                }
            }
        }
        return result
    }

    private func computeIou(a: BBox, b: BBox) -> Float {
        let ax2 = a.x + a.width;  let ay2 = a.y + a.height
        let bx2 = b.x + b.width;  let by2 = b.y + b.height
        let interX1 = max(a.x, b.x); let interY1 = max(a.y, b.y)
        let interX2 = min(ax2, bx2);  let interY2 = min(ay2, by2)
        let interArea = max(0, interX2 - interX1) * max(0, interY2 - interY1)
        let unionArea = a.width * a.height + b.width * b.height - interArea
        return unionArea <= 0 ? 0 : interArea / unionArea
    }

    private func fakeDetect() -> [TrackedObject] {
        guard fakeFrame > 0 else { return [] }

        let t = Float(fakeFrame) / 80.0

        // 차: 오른쪽에서 정면으로
        let centerX1: Float = 0.8
        let area1 = 0.02 + (0.43 * t)
        let side1 = sqrt(area1)
        let depth1 = 10.0 - (8.8 * t)
        let x1 = centerX1 - side1 / 2
        let y1 = 0.2 + (0.2 * t)

        let det1 = Detection(
            label: "차", confidence: 0.95,
            bbox: BBox(x: max(0, x1), y: max(0, y1), width: min(side1, 1.0), height: min(side1, 1.0)),
            originalBbox: BBox(x: max(0, x1), y: max(0, y1), width: min(side1, 1.0), height: min(side1, 1.0)),
            timestamp: Date().timeIntervalSince1970, trackId: 99, depth: depth1
        )

        // 자전거: 왼쪽에서 정면으로
        let centerX2: Float = 0.2
        let area2 = 0.02 + (0.38 * t)
        let side2 = sqrt(area2)
        let depth2 = 10.0 - (7.5 * t)
        let x2 = centerX2 - side2 / 2
        let y2 = 0.2 + (0.2 * t)

        let det2 = Detection(
            label: "자전거", confidence: 0.95,
            bbox: BBox(x: max(0, x2), y: max(0, y2), width: min(side2, 1.0), height: min(side2, 1.0)),
            originalBbox: BBox(x: max(0, x2), y: max(0, y2), width: min(side2, 1.0), height: min(side2, 1.0)),
            timestamp: Date().timeIntervalSince1970, trackId: 100, depth: depth2
        )

        if fakeFrame != lastProcessedFrame {
            lastProcessedFrame = fakeFrame

            if fakeTrackedObject == nil {
                fakeTrackedObject = TrackedObject(trackId: 99, label: "차", current: det1)
                fakeTrackedObject?.frameCount = 10
            } else {
                fakeTrackedObject?.update(newDetection: det1)
            }

            if fakeTrackedObject2 == nil {
                fakeTrackedObject2 = TrackedObject(trackId: 100, label: "자전거", current: det2)
                fakeTrackedObject2?.frameCount = 10
            } else {
                fakeTrackedObject2?.update(newDetection: det2)
            }
        }

        return [fakeTrackedObject!, fakeTrackedObject2!]
    }

    func startFakeScenario() {
        fakeTrackedObject = nil
        fakeTrackedObject2 = nil
        fakeFrame = 0
        lastProcessedFrame = -1
        fakeScenarioTimer?.invalidate()
        fakeScenarioTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.fakeFrame += 1
            if self.fakeFrame > 80 {
                self.fakeScenarioTimer?.invalidate()
                self.fakeTrackedObject = nil
                self.fakeTrackedObject2 = nil
                self.fakeFrame = 0
            }
        }
    }
}

// MARK: - Float clamp helper
extension Float {
    func clamped(to range: ClosedRange<Float>) -> Float {
        return min(max(self, range.lowerBound), range.upperBound)
    }
}
