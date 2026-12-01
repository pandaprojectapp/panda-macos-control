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
        print("Расчёт отдельных целей вентиляторов: тесты пройдены")
    }
}
