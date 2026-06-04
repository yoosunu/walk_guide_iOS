import Foundation

struct Alert {
    let trackId: Int
    let label: String
    let riskLevel: RiskLevel
    let alertType: AlertType
    let distance: Float?
    let timestamp: TimeInterval
    let message: String
    let centerX: Float  // 추가
}
