import Foundation

/// A snapshot of macOS's own fan curve: the speed macOS chose for each fan at each temperature,
/// learned while macOS drives the fans (no profile active). Stored per sensor in 1 °C steps.
struct NativeCurve: Codable, Equatable {
    /// sensor id → fan id → 121 buckets for 0…120 °C with the smoothed RPM (0 = not seen yet)
    var samples: [String: [String: [Double]]] = [:]

    mutating func learn(sensor: String, temperature: Double, fan: Int, rpm: Int) {
        guard temperature.isFinite, (0...120).contains(temperature), rpm > 0 else { return }
        var buckets = samples[sensor]?[String(fan)] ?? Array(repeating: 0, count: 121)
        let i = Int(temperature.rounded())
        buckets[i] = buckets[i] == 0 ? Double(rpm) : buckets[i] * 0.9 + Double(rpm) * 0.1
        samples[sensor, default: [:]][String(fan)] = buckets
    }

    /// macOS's speed for a fan at `temperature`: the highest learned speed at or below it (the curve never falls
    /// as it gets hotter); with only hotter samples, the coolest one. nil when nothing is learned for this sensor.
    func rpm(sensor: String, fan: Int, temperature: Double) -> Int? {
        guard temperature.isFinite, let b = samples[sensor]?[String(fan)], b.count == 121 else { return nil }
        let i = min(120, max(0, Int(temperature.rounded())))
        if let best = b[0...i].filter({ $0 > 0 }).max() { return Int(best.rounded()) }
        return b.first { $0 > 0 }.map { Int($0.rounded()) }
    }

    /// Temperatures already seen for a sensor, for the profile editor.
    func coverage(sensor: String) -> ClosedRange<Int>? {
        let seen = (samples[sensor] ?? [:]).values.flatMap { buckets in buckets.indices.filter { buckets[$0] > 0 } }
        guard let low = seen.min(), let high = seen.max() else { return nil }
        return low...high
    }
}

enum FanCurve {
    /// Adaptive curve: up to `from` the fan runs as macOS would (`native`); from `from` to `to` it ramps from
    /// that speed (or `lower`, whichever is higher) up to `upper`, so the profile only changes the part above `from`.
    /// Without a learned native speed the old behaviour remains: `lower` below `from`.
    static func rpm(temperature t: Double, from: Double, to: Double, fanMin: Int, fanMax: Int,
                    lower: Int, upper: Int, native: (Double) -> Int?) -> Int {
        func clamp(_ v: Int) -> Int { min(fanMax, max(fanMin, v)) }
        if t <= from { return clamp(native(t) ?? lower) }
        let start = min(upper, max(lower, native(from) ?? lower))
        let fraction = min(1, max(0, (t - from) / (to - from)))
        return clamp(start + Int((Double(upper - start) * fraction).rounded()))
    }
}

struct NativeCurveStore {
    var url: URL
    static var local: Self {
        Self(url: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/PandaFanControl/native-curve.json"))
    }
    func load() -> NativeCurve { (try? JSONDecoder().decode(NativeCurve.self, from: Data(contentsOf: url))) ?? NativeCurve() }
    func save(_ curve: NativeCurve) { try? JSONEncoder().encode(curve).write(to: url, options: .atomic) }
}
