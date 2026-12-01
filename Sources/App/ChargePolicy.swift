import Foundation

enum ChargeMode: String, Codable { case normal, fullCharge, pause, discharge }
enum CalibrationStep: String, Codable, CaseIterable {
    case chargeFull, dischargeLow, rechargeFull, dischargeToLimit
    var title: String {
        switch self {
        case .chargeFull: "Зарядка до 100%"
        case .dischargeLow: "Разрядка до 10%"
        case .rechargeFull: "Повторная зарядка до 100%"
        case .dischargeToLimit: "Разрядка до лимита"
        }
    }
}

struct ChargeSettings: Codable, Equatable {
    var enabled = true
    var limit = 80
    var sailing = 5
    var autoDischarge = false
    var heatProtection = false
    var maxTemperature = 35.0
    var calibrationWeeks = 0
    var lastCalibration: Date?
}

struct ChargeDecision: Equatable {
    var limit: Int
    var discharge: Bool
    var paused: Bool
    var heatPaused: Bool
}

enum ChargePolicy {
    /// Pure decision: which BCLM value and whether the adapter must be bypassed.
    static func decide(_ s: ChargeSettings, mode: ChargeMode, step: CalibrationStep?, pauseLevel: Int?,
                       level: Int, temperature: Double?, pluggedIn: Bool,
                       wasPaused: Bool, wasHeatPaused: Bool) -> ChargeDecision {
        func clamp(_ v: Int) -> Int { min(100, max(20, v)) }
        let limit = clamp(s.limit)
        if let step {
            switch step {
            case .chargeFull, .rechargeFull: return .init(limit: 100, discharge: false, paused: false, heatPaused: false)
            case .dischargeLow: return .init(limit: 20, discharge: pluggedIn && level > 10, paused: true, heatPaused: false)
            case .dischargeToLimit: return .init(limit: limit, discharge: pluggedIn && level > limit, paused: true, heatPaused: false)
            }
        }
        if !s.enabled || mode == .fullCharge { return .init(limit: 100, discharge: false, paused: false, heatPaused: false) }
        if mode == .pause { return .init(limit: clamp(pauseLevel ?? level), discharge: false, paused: true, heatPaused: false) }
        if mode == .discharge { return .init(limit: limit, discharge: pluggedIn && level > limit, paused: true, heatPaused: false) }
        if s.heatProtection, let t = temperature, t >= s.maxTemperature || (wasHeatPaused && t > s.maxTemperature - 2) {
            return .init(limit: clamp(min(level, limit)), discharge: false, paused: true, heatPaused: true)
        }
        let sailing = min(15, max(0, s.sailing))
        let paused = level >= limit || (wasPaused && level > limit - sailing)
        return .init(limit: paused ? clamp(limit - sailing) : limit,
                     discharge: s.autoDischarge && pluggedIn && level > limit, paused: paused, heatPaused: false)
    }
}
