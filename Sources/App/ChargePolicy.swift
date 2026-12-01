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
    /// `level` is the percentage macOS shows and every threshold uses it; `controlLevel` is the controller's own
    /// (raw) percentage that BCLM is compared with, so BCLM values are shifted by the gap between the two.
    static func decide(_ s: ChargeSettings, mode: ChargeMode, step: CalibrationStep?, pauseLevel: Int?,
                       level: Int, controlLevel: Int? = nil, temperature: Double?, pluggedIn: Bool,
                       wasPaused: Bool, wasHeatPaused: Bool) -> ChargeDecision {
        func clamp(_ v: Int) -> Int { min(100, max(20, v)) }
        let offset = (controlLevel ?? level) - level
        func hardware(_ v: Int) -> Int { clamp(v + offset) } // shown % -> controller %
        let limit = clamp(s.limit)
        if let step {
            switch step {
            case .chargeFull, .rechargeFull: return .init(limit: 100, discharge: false, paused: false, heatPaused: false)
            case .dischargeLow: return .init(limit: 20, discharge: pluggedIn && level > 10, paused: true, heatPaused: false)
            case .dischargeToLimit: return .init(limit: hardware(limit), discharge: pluggedIn && level > limit, paused: true, heatPaused: false)
            }
        }
        if !s.enabled || mode == .fullCharge { return .init(limit: 100, discharge: false, paused: false, heatPaused: false) }
        if mode == .pause { return .init(limit: clamp(pauseLevel ?? level), discharge: false, paused: true, heatPaused: false) }
        if mode == .discharge { return .init(limit: hardware(limit), discharge: pluggedIn && level > limit, paused: true, heatPaused: false) }
        if s.heatProtection, let t = temperature, t >= s.maxTemperature || (wasHeatPaused && t > s.maxTemperature - 2) {
            return .init(limit: hardware(min(level, limit)), discharge: false, paused: true, heatPaused: true)
        }
        let sailing = min(15, max(0, s.sailing))
        let paused = level >= limit || (wasPaused && level > limit - sailing)
        return .init(limit: hardware(paused ? limit - sailing : limit),
                     discharge: s.autoDischarge && pluggedIn && level > limit, paused: paused, heatPaused: false)
    }
}
