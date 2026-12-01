import Foundation

// swiftc Tests/charge-policy.swift Sources/App/ChargePolicy.swift -o .build/charge-policy-tests && .build/charge-policy-tests
@main enum ChargePolicyTests {
    static func main() {
        var s = ChargeSettings(); s.limit = 60; s.sailing = 5
        func d(_ level: Int, mode: ChargeMode = .normal, step: CalibrationStep? = nil, temp: Double? = 30, plugged: Bool = true, paused: Bool = false, heat: Bool = false, pauseLevel: Int? = nil) -> ChargeDecision {
            ChargePolicy.decide(s, mode: mode, step: step, pauseLevel: pauseLevel, level: level, temperature: temp, pluggedIn: plugged, wasPaused: paused, wasHeatPaused: heat)
        }
        precondition(d(40) == .init(limit: 60, discharge: false, paused: false, heatPaused: false))
        precondition(d(60) == .init(limit: 55, discharge: false, paused: true, heatPaused: false))
        precondition(d(57, paused: true).limit == 55)           // sailing: no top-up inside the window
        precondition(d(55, paused: true).limit == 60)           // window left: charge again
        precondition(d(75).discharge == false)
        s.autoDischarge = true
        precondition(d(75).discharge && !d(75, plugged: false).discharge && !d(60).discharge)
        precondition(d(50, mode: .fullCharge).limit == 100)
        precondition(d(50, mode: .pause, pauseLevel: 47).limit == 47)
        precondition(d(10, mode: .pause, pauseLevel: 10).limit == 20) // firmware floor
        precondition(d(70, mode: .discharge).discharge && !d(60, mode: .discharge).discharge)
        // macOS shows 2 points more than the controller: BCLM shifts so charging stops at the shown limit.
        func shifted(_ level: Int, raw: Int, paused: Bool = false) -> ChargeDecision {
            ChargePolicy.decide(s, mode: .normal, step: nil, pauseLevel: nil, level: level, controlLevel: raw, temperature: 30, pluggedIn: false, wasPaused: paused, wasHeatPaused: false)
        }
        precondition(shifted(50, raw: 48) == .init(limit: 58, discharge: false, paused: false, heatPaused: false))
        precondition(shifted(60, raw: 58).paused && shifted(60, raw: 58).limit == 53)
        precondition(shifted(50, raw: 52).limit == 62) // controller ahead of macOS: allow it a bit higher
        precondition(shifted(99, raw: 97, paused: false).limit < 100)
        s.heatProtection = true; s.maxTemperature = 35
        precondition(d(40, temp: 36) == .init(limit: 40, discharge: false, paused: true, heatPaused: true))
        precondition(d(40, temp: 34, heat: true).heatPaused)    // 2 °C hysteresis
        precondition(!d(40, temp: 32.9, heat: true).heatPaused)
        precondition(d(40, temp: nil).limit == 60)
        precondition(d(30, step: .chargeFull).limit == 100)
        precondition(d(50, step: .dischargeLow).discharge && !d(10, step: .dischargeLow).discharge)
        s.enabled = false
        precondition(d(90).limit == 100)
        print("Политика зарядки: тесты пройдены")
    }
}
