import Foundation

// swiftc Tests/fan-curve.swift Sources/App/FanCurve.swift -o .build/fan-curve-tests && .build/fan-curve-tests
@main enum FanCurveTests {
    static func main() {
        func rpm(_ t: Double, start: Int?, lower: Int = 1800, upper: Int = 5300) -> Int {
            FanCurve.rpm(temperature: t, from: 50, to: 80, fanMin: 1800, fanMax: 5300, lower: lower, upper: upper, start: start)
        }
        precondition(rpm(50, start: 1800) == 1800)            // takes over at macOS's speed
        precondition(rpm(65, start: 1800) == 1800 + 1750)     // halfway to the maximum
        precondition(rpm(80, start: 1800) == 5300 && rpm(95, start: 1800) == 5300)
        precondition(rpm(50, start: 3000) == 3000 && rpm(65, start: 3000) == 4150) // macOS already faster: no drop
        precondition(rpm(48, start: 3000) == 3000)            // inside the hysteresis band: holds the start speed
        precondition(rpm(60, start: nil) == rpm(60, start: 1800)) // unknown start: from the fan's minimum
        precondition(rpm(50, start: 1800, lower: 2500) == 2500) // manual curve: "RPM от" is the floor
        precondition(rpm(50, start: 6000, upper: 4000) == 4000) // never above the profile's ceiling
        precondition(rpm(50, start: 9000) == 5300)            // and never outside the fan's limits

        typealias O = FanCurve.Owner
        precondition(FanCurve.owner(temperature: 50, from: 50, hysteresis: 3, current: .macOS) == .profile)
        precondition(FanCurve.owner(temperature: 49, from: 50, hysteresis: 3, current: .macOS) == .macOS)
        precondition(FanCurve.owner(temperature: 48, from: 50, hysteresis: 3, current: .profile) == .profile) // band: stay
        precondition(FanCurve.owner(temperature: 46.9, from: 50, hysteresis: 3, current: .profile) == .macOS)
        precondition(FanCurve.owner(temperature: 49.9, from: 50, hysteresis: -1, current: .profile) == .macOS) // bad value: no band
        print("Кривая вентиляторов: тесты пройдены")
    }
}
