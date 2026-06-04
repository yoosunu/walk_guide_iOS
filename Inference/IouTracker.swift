import Foundation

class IouTracker {

    private var nextId = 0
    var trackedObjects: [Int: TrackedObject] = [:]

    struct KalmanState {
        var x, y, w, h: Float
        var vx: Float = 0
        var vy: Float = 0
        var vw: Float = 0
        var vh: Float = 0

        func predict() -> KalmanState {
            return KalmanState(
                x: x + vx, y: y + vy,
                w: w + vw, h: h + vh,
                vx: vx, vy: vy, vw: vw, vh: vh
            )
        }

        mutating func update(measX: Float, measY: Float, measW: Float, measH: Float) {
            let gain: Float = 0.5
            vx = (measX - x) * gain
            vy = (measY - y) * gain
            vw = (measW - w) * gain
            vh = (measH - h) * gain
            x = x + (measX - x) * gain
            y = y + (measY - y) * gain
            w = w + (measW - w) * gain
            h = h + (measH - h) * gain
        }

        func toBBox() -> BBox {
            return BBox(
                x: min(max(x, 0), 1),
                y: min(max(y, 0), 1),
                width: min(max(w, 0), 1),
                height: min(max(h, 0), 1)
            )
        }
    }

    class TrackInfo {
        let id: Int
        let label: String
        var bbox: BBox
        var originalBbox: BBox
        var kalman: KalmanState
        var predictedBbox: BBox
        var missed: Int = 0

        init(id: Int, label: String, bbox: BBox, originalBbox: BBox, kalman: KalmanState, predictedBbox: BBox) {
            self.id = id
            self.label = label
            self.bbox = bbox
            self.originalBbox = originalBbox
            self.kalman = kalman
            self.predictedBbox = predictedBbox
        }
    }

    private var trackInfos: [Int: TrackInfo] = [:]

    func update(detections: [Detection]) -> [TrackedObject] {
        // Kalman 예측
        for track in trackInfos.values {
            let predicted = track.kalman.predict()
            track.predictedBbox = predicted.toBBox()
        }

        if detections.isEmpty {
            trackInfos.values.forEach { $0.missed += 1 }
            trackInfos = trackInfos.filter { $0.value.missed <= AppConfig.trackerMaxMissed }
            trackedObjects = trackedObjects.filter { trackInfos[$0.key] != nil }
            return Array(trackedObjects.values)
        }

        var matched = Set<Int>()

        for det in detections {
            var bestIou = AppConfig.iouThreshold
            var bestId = -1

            for (id, track) in trackInfos {
                guard track.label == det.label else { continue }
                let iou = computeIou(a: det.originalBbox, b: track.predictedBbox)
                if iou > bestIou {
                    bestIou = iou
                    bestId = id
                }
            }

            if bestId != -1 && !matched.contains(bestId) {
                // 기존 track 업데이트
                let track = trackInfos[bestId]!
                track.kalman.update(
                    measX: det.originalBbox.x,
                    measY: det.originalBbox.y,
                    measW: det.originalBbox.width,
                    measH: det.originalBbox.height
                )
                track.bbox = det.bbox
                track.originalBbox = det.originalBbox
                track.missed = 0
                matched.insert(bestId)

                // TrackedObject 업데이트
                let newDetection = Detection(
                    label: det.label,
                    confidence: det.confidence,
                    bbox: det.bbox,
                    originalBbox: det.originalBbox,
                    timestamp: det.timestamp,
                    trackId: bestId,
                    depth: det.depth
                )
                if let obj = trackedObjects[bestId] {
                    obj.update(newDetection: newDetection)
                } else {
                    trackedObjects[bestId] = TrackedObject(
                        trackId: bestId,
                        label: det.label,
                        current: newDetection
                    )
                }
            } else {
                // 새 track 생성
                let newId = nextId
                nextId += 1
                let kalman = KalmanState(
                    x: det.originalBbox.x,
                    y: det.originalBbox.y,
                    w: det.originalBbox.width,
                    h: det.originalBbox.height
                )
                trackInfos[newId] = TrackInfo(
                    id: newId,
                    label: det.label,
                    bbox: det.bbox,
                    originalBbox: det.originalBbox,
                    kalman: kalman,
                    predictedBbox: det.originalBbox
                )

                let newDetection = Detection(
                    label: det.label,
                    confidence: det.confidence,
                    bbox: det.bbox,
                    originalBbox: det.originalBbox,
                    timestamp: det.timestamp,
                    trackId: newId,
                    depth: det.depth
                )
                trackedObjects[newId] = TrackedObject(
                    trackId: newId,
                    label: det.label,
                    current: newDetection
                )
            }
        }

        // missed 업데이트 + 제거
        for (id, track) in trackInfos {
            if !matched.contains(id) {
                // 화면 밖이면 즉시 제거
                let bbox = track.bbox
                if bbox.x > 1.0 || bbox.x + bbox.width < 0 || bbox.y > 1.0 {
                    track.missed = AppConfig.trackerMaxMissed + 1
                } else {
                    track.missed += 1
                }
            }
        }
        trackInfos = trackInfos.filter { $0.value.missed <= AppConfig.trackerMaxMissed }
        trackedObjects = trackedObjects.filter { trackInfos[$0.key] != nil }

        return Array(trackedObjects.values)
    }

    private func computeIou(a: BBox, b: BBox) -> Float {
        let ax2 = a.x + a.width;  let ay2 = a.y + a.height
        let bx2 = b.x + b.width;  let by2 = b.y + b.height

        let interX1 = max(a.x, b.x);  let interY1 = max(a.y, b.y)
        let interX2 = min(ax2, bx2);   let interY2 = min(ay2, by2)

        let interArea = max(0, interX2 - interX1) * max(0, interY2 - interY1)
        let unionArea = a.width * a.height + b.width * b.height - interArea

        return unionArea <= 0 ? 0 : interArea / unionArea
    }
}
