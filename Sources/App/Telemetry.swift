import Foundation
import SMCReader

struct Fan: Identifiable {
    let id: Int
    let rpm: Int?
    let minimum: Int?
    let maximum: Int?
    var target: Int? = nil
    var mode: Int? = nil

    /// On Apple Silicon `thermalmonitord` uses mode 0 or 3 for automatic control; manual override is 1.
    var isAutomatic: Bool { mode == 0 || mode == 3 }
    var isManual: Bool { mode == 1 }
}

struct Sensor: Identifiable, Hashable { let id: String; let name: String; let temperature: Double }
struct Snapshot { var fans: [Fan] = []; var sensors: [Sensor] = []; var activeSensor: String? }

enum Telemetry {
    static func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { ($0 << 8) | UInt32($1) } }
    private static func decodeKey(_ key: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((key >> 24) & 0xFF),
            UInt8((key >> 16) & 0xFF),
            UInt8((key >> 8) & 0xFF),
            UInt8(key & 0xFF),
        ]
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }

    /// One AppleSMC connection for the app's lifetime; opening one per tick cost more than the reads.
    static let shared: UInt32 = panda_smc_open()

    static func read() -> Snapshot {
        shared == 0 ? Snapshot() : read(connection: shared)
    }

    /// Reads battery temperature from SMC (`TB0T`) as a fallback when IOKit omits it.
    static func batteryTemperature(connection conn: UInt32 = shared) -> Double? {
        guard conn != 0, let t = readNumber(connection: conn, keyCode: code("TB0T"))?.0, (1...85).contains(t) else { return nil }
        return t
    }

    private struct Discovery {
        var pointSensors: [(id: String, name: String, key: UInt32)] = []
        var cpuPKeys: [UInt32] = []
        var cpuEKeys: [UInt32] = []
        var gpuKeys: [UInt32] = []
    }

    /// Fan count, hardware limits and available sensor keys are fixed per machine: discover once.
    private static var fixed: [String: Double?] = [:]
    private static var cachedDiscovery: [UInt32: Discovery] = [:]
    private static let fixedLock = NSLock()

    private static func readNumber(connection conn: UInt32, keyCode: UInt32) -> (Double, UInt32, UInt8)? {
        var raw = PandaSMCValue()
        guard panda_smc_read(conn, keyCode, &raw) else { return nil }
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

    private static func discoverSensors(connection conn: UInt32) -> Discovery {
        fixedLock.lock()
        if let existing = cachedDiscovery[conn] {
            fixedLock.unlock()
            return existing
        }
        fixedLock.unlock()

        var d = Discovery()
        #if arch(arm64)
        let candidates: [(id: String, name: String, alternatives: [String])] = [
            ("TVC0", "CPU (пик)", ["TVC0"]),
            ("TCMb", "CPU / SoC Die", ["TCMb"]),
            ("TVG0", "GPU (пик)", ["TVG0"]),
            ("TVN0", "Neural Engine", ["TVN0"]),
            ("TB0T", "Аккумулятор", ["TB0T"]),
            ("TH0A", "SSD / NAND", ["TH0A", "TH0a"]),
            ("TW0P", "Wi-Fi", ["TW0P"]),
            ("Ts1P", "Корпус (упор для рук)", ["Ts1P", "Ts0P"]),
            ("TaLR", "Корпус / Воздух", ["TaLR"]),
        ]
        for group in candidates {
            for candidate in group.alternatives {
                let k = code(candidate)
                if let temp = readNumber(connection: conn, keyCode: k)?.0, (1...120).contains(temp) {
                    d.pointSensors.append((candidate, group.name, k))
                    break
                }
            }
        }
        let total = panda_smc_key_count(conn)
        for index in 0..<total {
            var key: UInt32 = 0
            guard panda_smc_key_by_index(conn, index, &key) else { continue }
            let kStr = decodeKey(key)
            guard kStr.count == 4 else { continue }
            if kStr.hasPrefix("Tp"), let t = readNumber(connection: conn, keyCode: key)?.0, (1...120).contains(t) {
                d.cpuPKeys.append(key)
            } else if kStr.hasPrefix("Te"), let t = readNumber(connection: conn, keyCode: key)?.0, (1...120).contains(t) {
                d.cpuEKeys.append(key)
            } else if kStr.hasPrefix("Tg"), let t = readNumber(connection: conn, keyCode: key)?.0, (1...120).contains(t) {
                d.gpuKeys.append(key)
            }
        }
        #else
        let intelLabels: [(String, String)] = [
            ("TC0D", "CPU Die"), ("TC0E", "CPU Core"), ("TC0P", "CPU Proximity"),
            ("TG0D", "GPU Die"), ("TG0P", "GPU Proximity"), ("Th0H", "Heatpipe"), ("Ts0P", "Palm Rest"),
        ]
        for (key, name) in intelLabels {
            let k = code(key)
            if let temp = readNumber(connection: conn, keyCode: k)?.0, (1...120).contains(temp) {
                d.pointSensors.append((key, name, k))
            }
        }
        #endif

        fixedLock.lock()
        cachedDiscovery[conn] = d
        fixedLock.unlock()
        return d
    }

    static func read(connection conn: UInt32) -> Snapshot {
        func constant(_ key: String) -> Double? {
            fixedLock.lock()
            if let known = fixed[key] {
                fixedLock.unlock()
                return known
            }
            fixedLock.unlock()
            let v = readNumber(connection: conn, keyCode: code(key))?.0
            fixedLock.lock()
            fixed[key] = v
            fixedLock.unlock()
            return v
        }
        func rpm(_ x: Double?) -> Int? { guard let x, (0...12_000).contains(x) else { return nil }; return Int(x.rounded()) }

        var out = Snapshot()
        if let count = constant("FNum"), (0...8).contains(count), count.rounded() == count {
            out.fans = (0..<Int(count)).map { i in
                let modeKey = panda_smc_fan_mode_key(conn, UInt32(i))
                let mode = modeKey != 0 ? readNumber(connection: conn, keyCode: modeKey).flatMap { reading in
                    reading.1 == code("ui8 ") ? Int(reading.0) : nil
                } : nil
                return Fan(id: i, rpm: rpm(readNumber(connection: conn, keyCode: code("F\(i)Ac"))?.0),
                           minimum: rpm(constant("F\(i)Mn")), maximum: rpm(constant("F\(i)Mx")),
                           target: rpm(readNumber(connection: conn, keyCode: code("F\(i)Tg"))?.0), mode: mode)
            }
        }

        let discovery = discoverSensors(connection: conn)
        for item in discovery.pointSensors {
            if let temp = readNumber(connection: conn, keyCode: item.key)?.0, (1...120).contains(temp) {
                out.sensors.append(Sensor(id: item.id, name: item.name, temperature: temp))
            }
        }
        func maxTemp(_ keys: [UInt32]) -> Double? {
            var peak: Double?
            for key in keys {
                if let temp = readNumber(connection: conn, keyCode: key)?.0, (1...120).contains(temp) {
                    peak = max(peak ?? temp, temp)
                }
            }
            return peak
        }
        if let t = maxTemp(discovery.cpuPKeys) { out.sensors.append(Sensor(id: "SYN_CPU_P", name: "CPU P/Super-ядра (макс.)", temperature: t)) }
        if let t = maxTemp(discovery.cpuEKeys) { out.sensors.append(Sensor(id: "SYN_CPU_E", name: "CPU E-ядра (макс.)", temperature: t)) }
        if let t = maxTemp(discovery.gpuKeys) { out.sensors.append(Sensor(id: "SYN_GPU", name: "GPU ядра (макс.)", temperature: t)) }

        out.sensors.sort { ($0.name, $0.id) < ($1.name, $1.id) }
        let preferred = ["TVC0", "SYN_CPU_P", "TCMb", "TC0E", "TC0D", "TC0P", "SYN_GPU", "TVG0"]
        out.activeSensor = preferred.first(where: { id in out.sensors.contains { $0.id == id } }) ?? out.sensors.first?.id
        return out
    }
}

enum FanTargets {
    /// Per-fan targets while the profile drives the fans; `starts` are the fans' speeds when it took over from macOS.
    static func rpm(for preset: Preset, temperature: Double, fans: [Fan], starts: [Int: Int] = [:]) -> [Int: Int]? {
        guard preset.valid, temperature.isFinite, !fans.isEmpty else { return nil }
        var targets: [Int: Int] = [:]
        for fan in fans {
            guard let minimum = fan.minimum, let maximum = fan.maximum,
                  minimum > 0, maximum >= minimum, targets[fan.id] == nil else { return nil }
            let lower = preset.mode == .autoRange ? minimum : min(maximum, max(minimum, preset.minimumRPM))
            let upper = preset.mode == .autoRange ? maximum : min(maximum, max(minimum, preset.maximumRPM))
            targets[fan.id] = FanCurve.rpm(temperature: temperature, from: preset.minimumTemperature, to: preset.maximumTemperature,
                                           fanMin: minimum, fanMax: maximum, lower: lower, upper: upper, start: starts[fan.id])
        }
        return targets
    }
}
