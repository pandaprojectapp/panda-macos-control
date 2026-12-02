import Foundation

/// The profile only owns the part of the curve above its "От". Below it the fans are handed back to macOS
/// (its own controller, with all of its logic); above it the profile ramps from the speed macOS had at the
/// moment of the handover up to `upper` at "До", so there is no jump either way.
enum FanCurve {
    /// Target RPM while the profile drives the fans. `start` is the fan's speed when the profile took over from macOS.
    static func rpm(temperature t: Double, from: Double, to: Double, fanMin: Int, fanMax: Int,
                    lower: Int, upper: Int, start: Int?) -> Int {
        func clamp(_ v: Int) -> Int { min(fanMax, max(fanMin, v)) }
        let base = min(upper, max(lower, start ?? lower))
        let fraction = min(1, max(0, (t - from) / (to - from)))
        return clamp(base + Int((Double(upper - base) * fraction).rounded()))
    }

    enum Owner: Equatable { case macOS, profile }

    /// Who should drive the fans: the profile from "От" up, macOS once it is `hysteresis` degrees below "От"
    /// again; in between nothing changes, so the fans are not switched back and forth.
    static func owner(temperature t: Double, from: Double, hysteresis: Double, current: Owner) -> Owner {
        if t >= from { return .profile }
        if t < from - max(0, hysteresis) { return .macOS }
        return current
    }
}
