import Foundation

struct Detection {
    let label: String
    let confidence: Float
    let bbox: BBox
    let originalBbox: BBox
    let timestamp: TimeInterval
    let trackId: Int
    let depth: Float?

    init(
        label: String,
        confidence: Float,
        bbox: BBox,
        originalBbox: BBox? = nil,
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        trackId: Int = -1,
        depth: Float? = nil
    ) {
        self.label = label
        self.confidence = confidence
        self.bbox = bbox
        self.originalBbox = originalBbox ?? bbox
        self.timestamp = timestamp
        self.trackId = trackId
        self.depth = depth
    }
}
