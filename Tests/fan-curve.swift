import Foundation

// swiftc Tests/fan-curve.swift Sources/App/FanCurve.swift -o .build/fan-curve-tests && .build/fan-curve-tests
@main enum FanCurveTests {
    static func main() {
        var native = NativeCurve()
        precondition(native.rpm(sensor: "TC0E", fan: 0, temperature: 50) == nil)
        for _ in 0..<5 { native.learn(sensor: "TC0E", temperature: 45, fan: 0, rpm: 1800) }
        native.learn(sensor: "TC0E", temperature: 60, fan: 0, rpm: 2600)
        native.learn(sensor: "TC0E", temperature: 70, fan: 0, rpm: 2400) // noise: the curve must not fall
        precondition(native.rpm(sensor: "TC0E", fan: 0, temperature: 45) == 1800)
        precondition(native.rpm(sensor: "TC0E", fan: 0, temperature: 55) == 1800)
        precondition(native.rpm(sensor: "TC0E", fan: 0, temperature: 75) == 2600)
        precondition(native.rpm(sensor: "TC0E", fan: 0, temperature: 30) == 1800) // only hotter samples: the coolest one
        precondition(native.rpm(sensor: "TC0E", fan: 1, temperature: 50) == nil)
        precondition(native.coverage(sensor: "TC0E") == 45...70)
        native.learn(sensor: "TC0E", temperature: 45, fan: 0, rpm: 2800)
        precondition(native.rpm(sensor: "TC0E", fan: 0, temperature: 45) == 1900) // smoothed, not jumping

        let curve = { (t: Double) in t < 60 ? 1800 : 2600 } // macOS: minimum until 60 °C
        func rpm(_ t: Double, lower: Int = 1800, native: @escaping (Double) -> Int? = curve) -> Int {
            FanCurve.rpm(temperature: t, from: 50, to: 80, fanMin: 1800, fanMax: 5300, lower: lower, upper: 5300, native: native)
        }
        precondition(rpm(40) == 1800 && rpm(50) == 1800)  // below "from": as macOS
        precondition(rpm(65) == 1800 + 1750)              // above: ramps from macOS's speed at 50 °C to the maximum
        precondition(rpm(80) == 5300 && rpm(95) == 5300)
        let busy = { (_: Double) -> Int? in 3000 }        // macOS already faster at "from": start there, no jump down
        precondition(rpm(50, native: busy) == 3000 && rpm(51, native: busy) > 3000)
        precondition(rpm(40, native: { _ in nil }) == 1800) // nothing learned: old behaviour
        precondition(rpm(50, lower: 2500, native: { _ in nil }) == 2500)
        precondition(rpm(30, native: { _ in 9000 }) == 5300) // clamped to the fan's limits
        let data = try! JSONEncoder().encode(native)
        precondition(try! JSONDecoder().decode(NativeCurve.self, from: data) == native)
        print("Кривая вентиляторов: тесты пройдены")
    }
}
