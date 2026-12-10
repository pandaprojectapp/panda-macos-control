import Foundation

@main enum FanTargetTests {
    static func main() {
        let fans = [Fan(id: 0, rpm: 3001, minimum: 1836, maximum: 5297),
                    Fan(id: 1, rpm: 2794, minimum: 1700, maximum: 4905)]
        var preset = Preset(id: UUID(), name: "Сток", minimumTemperature: 50,
                            maximumTemperature: 80, minimums: [1836, 1700])
        func target(_ temperature: Double, _ limits: [Fan]) -> [Int: Int]? {
            FanTargets.rpm(for: preset, temperature: temperature, fans: limits)
        }
        precondition(target(49, fans) == [0: 1836, 1: 1700])
        precondition(target(50, fans) == [0: 1836, 1: 1700])
        precondition(target(75.3, fans) == [0: 4755, 1: 4403])
        precondition(target(80, fans) == [0: 5297, 1: 4905])
        precondition(target(95, fans) == [0: 5297, 1: 4905])
        precondition(target(.nan, fans) == nil)
        precondition(target(80, []) == nil)
        precondition(target(80, [Fan(id: 0, rpm: nil, minimum: 1800, maximum: nil)]) == nil)
        preset.mode = .manualCurve
        preset.minimumRPM = 2500
        preset.maximumRPM = 4000
        precondition(target(65, fans) == [0: 3250, 1: 3250])
        preset.maximumTemperature = 50
        precondition(target(80, fans) == nil)

        // Single-fan Apple Silicon (Mac17,2) with zero-RPM idle
        let m5Fans = [Fan(id: 0, rpm: 0, minimum: 2317, maximum: 6550)]
        var m5Preset = Preset(id: UUID(), name: "M5", minimumTemperature: 50, maximumTemperature: 85, minimums: [2317])
        precondition(FanTargets.rpm(for: m5Preset, temperature: 50, fans: m5Fans, starts: [0: 0]) == [0: 2317])
        precondition(FanTargets.rpm(for: m5Preset, temperature: 85, fans: m5Fans, starts: [0: 0]) == [0: 6550])
        m5Preset.mode = .manualCurve
        m5Preset.minimumRPM = 3000
        m5Preset.maximumRPM = 5000
        precondition(FanTargets.rpm(for: m5Preset, temperature: 67.5, fans: m5Fans, starts: [0: 0]) == [0: 4000])

        // Tolerant Preset decoding from partial JSON
        let partial = try! JSONDecoder().decode(Preset.self, from: #"{"name":"Частичный"}"#.data(using: .utf8)!)
        precondition(partial.name == "Частичный" && partial.valid && partial.mode == .autoRange && partial.hysteresis == 3)

        print("Расчёт отдельных целей вентиляторов: тесты пройдены")
    }
}
