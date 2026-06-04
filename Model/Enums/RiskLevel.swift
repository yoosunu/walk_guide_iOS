enum RiskLevel: Int, Comparable {
    case ignore = 0
        case caution = 1
        case warning = 2
        case special = 3
        case critical = 4

    static func < (lhs: RiskLevel, rhs: RiskLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
