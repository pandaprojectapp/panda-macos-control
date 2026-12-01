import Foundation
import SMCReader

struct Fan: Identifiable {
    let id: Int
    let rpm: Int?
    let minimum: Int?
    let maximum: Int?
    var target: Int? = nil
    var mode: Int? = nil
}
struct Sensor: Identifiable, Hashable { let id: String; let name: String; let temperature: Double }
struct Snapshot { var fans: [Fan] = []; var sensors: [Sensor] = []; var activeSensor: String? }

enum Telemetry {
    static func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { ($0 << 8) | UInt32($1) } }
    static func read() -> Snapshot {
        let conn = panda_smc_open(); guard conn != 0 else { return Snapshot() }; defer { panda_smc_close(conn) }
        return read(connection: conn)
    }

    static func read(connection conn: UInt32) -> Snapshot {
        func value(_ key: String) -> (Double, UInt32, UInt8)? {
            var raw = PandaSMCValue(); guard panda_smc_read(conn, code(key), &raw) else { return nil }
            let bytes = withUnsafeBytes(of: raw.bytes) { Array($0.prefix(Int(raw.size))) }
            let integer = bytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            let number: Double
            switch (raw.type, bytes.count) {
            case (code("ui8 "), 1), (code("ui16"), 2): number = Double(integer)
            case (code("fpe2"), 2): number = Double(integer) / 4
            case (code("sp78"), 2): number = Double(Int16(bitPattern: UInt16(integer))) / 256
            case (code("flt "), 4): number = Double(Float(bitPattern: integer.byteSwapped))
            default: return nil
            }
            return number.isFinite ? (number, raw.type, raw.attributes) : nil
        }
        func rpm(_ x: Double?) -> Int? { guard let x, (0...12_000).contains(x) else { return nil }; return Int(x.rounded()) }
        var out = Snapshot()
        if let count = value("FNum")?.0, (1...8).contains(count), count.rounded() == count {
            out.fans = (0..<Int(count)).map { i in
                let mode = value("F\(i)Md").flatMap { reading in
                    reading.1 == code("ui8 ") ? Int(reading.0) : nil
                }
                return Fan(id: i, rpm: rpm(value("F\(i)Ac")?.0),
                           minimum: rpm(value("F\(i)Mn")?.0), maximum: rpm(value("F\(i)Mx")?.0),
                           target: rpm(value("F\(i)Tg")?.0), mode: mode)
            }
        }
        let labels = ["TC0D":"CPU Die", "TC0E":"CPU Core", "TC0P":"CPU Proximity", "TG0D":"GPU Die", "TG0P":"GPU Proximity", "Th0H":"Heatpipe", "Ts0P":"Palm Rest"]
        for (key, name) in labels { if let temp = value(key)?.0, (1...120).contains(temp) { out.sensors.append(Sensor(id: key, name: name, temperature: temp)) } }
        out.sensors.sort { ($0.name, $0.id) < ($1.name, $1.id) }
        out.activeSensor = out.sensors.first?.id
        return out
    }
}

enum FanTargets {
    static func rpm(for preset: Preset, temperature: Double, fans: [Fan]) -> [Int: Int]? {
        guard preset.valid, temperature.isFinite, !fans.isEmpty else { return nil }
        let fraction = min(1, max(0, (temperature - preset.minimumTemperature) /
            (preset.maximumTemperature - preset.minimumTemperature)))
        var targets: [Int: Int] = [:]
        for fan in fans {
            guard let minimum = fan.minimum, let maximum = fan.maximum,
                  minimum > 0, maximum >= minimum, targets[fan.id] == nil else { return nil }
            let lower = preset.mode == .autoRange ? minimum : min(maximum, max(minimum, preset.minimumRPM))
            let upper = preset.mode == .autoRange ? maximum : min(maximum, max(minimum, preset.maximumRPM))
            targets[fan.id] = lower + Int((Double(upper - lower) * fraction).rounded())
        }
        return targets
    }
}
