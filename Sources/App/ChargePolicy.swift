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

    /// While Panda intentionally blocks adapter inflow (CHIE/CH0I or DisableInflow), IOKit reports the adapter
    /// as disconnected even though the cable is still plugged in.
    static func effectivelyPlugged(physicallyConnected: Bool, discharging: Bool) -> Bool {
        physicallyConnected || discharging
    }

    /// Without hardware charge-pause support (e.g. M5 + macOS 27), automatic discharge would micro-cycle the battery;
    /// allow inflow blocking only for explicit discharge or calibration steps.
    static func shouldDisableInflow(_ decision: ChargeDecision, supportsChargeControl: Bool, explicitDischarge: Bool) -> Bool {
        decision.discharge && (supportsChargeControl || explicitDischarge)
    }
}

/// A time window with its own charge limit, e.g. "23:00–9:00 → 55%". Outside every window the main limit applies.
struct LimitPeriod: Codable, Identifiable, Hashable {
    var id = UUID()
    var enabled = true
    var name = "Ночь"
    var limit = 60
    var start = 23 * 60 // minutes after midnight
    var end = 9 * 60    // equal to start = the whole day
    var weekdays: Set<Int> = Set(1...7) // Calendar weekday of the day the window starts; 1 = воскресенье
    /// When the window ends while the Mac is still on the adapter and the next limit is lower,
    /// keep this window's limit (no discharge) until the adapter is unplugged.
    var keepUntilUnplugged = false

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let c = calendar.dateComponents([.hour, .minute, .weekday], from: date)
        return contains(day: c.weekday ?? 1, minute: (c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    func contains(day: Int, minute: Int) -> Bool {
        guard enabled, !weekdays.isEmpty else { return false }
        if start == end { return weekdays.contains(day) }
        if start < end { return weekdays.contains(day) && minute >= start && minute < end }
        // Overnight window: the part after midnight belongs to the previous day.
        if minute >= start { return weekdays.contains(day) }
        return minute < end && weekdays.contains(day == 1 ? 7 : day - 1)
    }

    /// For each enabled period, the names of the periods it shares time with (checked in 15-minute steps over a week).
    static func overlaps(_ periods: [LimitPeriod]) -> [UUID: [String]] {
        var result: [UUID: [String]] = [:]
        for day in 1...7 {
            for minute in stride(from: 0, to: 1440, by: 15) {
                let hit = periods.filter { $0.contains(day: day, minute: minute) }
                guard hit.count > 1 else { continue }
                for p in hit { for other in hit where other.id != p.id && !(result[p.id] ?? []).contains(other.name) { result[p.id, default: []].append(other.name) } }
            }
        }
        return result
    }

    /// When the occurrence running at `date` ends (the next time the clock reaches `end`).
    func occurrenceEnd(after date: Date, calendar: Calendar = .current) -> Date? {
        calendar.nextDate(after: date, matching: DateComponents(hour: end / 60, minute: end % 60), matchingPolicy: .nextTime)
    }

    /// The first enabled window in the list wins when several overlap.
    static func active(_ periods: [LimitPeriod], at date: Date, calendar: Calendar = .current) -> LimitPeriod? {
        periods.first { $0.contains(date, calendar: calendar) }
    }

    /// When the active window changes next (within 8 days) and which one takes over (nil = the main limit).
    static func nextChange(_ periods: [LimitPeriod], after date: Date, calendar: Calendar = .current) -> (date: Date, period: LimitPeriod?)? {
        let current = active(periods, at: date, calendar: calendar)?.id
        let today = calendar.startOfDay(for: date)
        let marks = Set((0...8).flatMap { day in
            periods.filter(\.enabled).flatMap { [$0.start, $0.end] }.compactMap { minute -> Date? in
                guard let d = calendar.date(byAdding: .day, value: day, to: today) else { return nil }
                return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: d)
            }
        })
        for mark in marks.sorted() where mark > date {
            let next = active(periods, at: mark, calendar: calendar)
            if next?.id != current { return (mark, next) }
        }
        return nil
    }
}

/// One running period switched off by hand until its end, after which the schedule continues as usual.
struct PeriodSkip: Codable, Equatable {
    var id: UUID
    var until: Date
}

extension LimitPeriod {
    // Tolerant decoding: settings saved before a field existed still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = LimitPeriod()
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? d.id
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        limit = try c.decodeIfPresent(Int.self, forKey: .limit) ?? d.limit
        start = try c.decodeIfPresent(Int.self, forKey: .start) ?? d.start
        end = try c.decodeIfPresent(Int.self, forKey: .end) ?? d.end
        weekdays = try c.decodeIfPresent(Set<Int>.self, forKey: .weekdays) ?? d.weekdays
        keepUntilUnplugged = try c.decodeIfPresent(Bool.self, forKey: .keepUntilUnplugged) ?? d.keepUntilUnplugged
    }

    /// "Keep until unplugged": when a period with the option ends on the adapter and the next limit is lower, the
    /// battery keeps the charge it has (no discharge down to the new limit) until it is unplugged or the charge has
    /// come down to the new limit by itself. The new limit still applies to charging, so nothing is topped up.
    /// Returns the id of the period whose charge is kept, or nil.
    static func keptCharge(previous: LimitPeriod?, scheduled: LimitPeriod?, held: UUID?, periods: [LimitPeriod],
                           limit: Int, level: Int, pluggedIn: Bool) -> UUID? {
        guard pluggedIn, level > limit else { return nil }
        if let held, periods.contains(where: { $0.id == held && $0.enabled && $0.keepUntilUnplugged }) { return held }
        guard let p = previous, p.keepUntilUnplugged, p.id != scheduled?.id, p.limit > limit,
              periods.contains(where: { $0.id == p.id && $0.enabled }) else { return nil }
        return p.id
    }
}

struct HelperCapabilities: Equatable {
    enum ChargeBackend: String, Equatable { case bclm, chte, ch0b, unsupported = "none" }
    enum AdapterBackend: String, Equatable { case chie, ch0i, unsupported = "none" }

    var fans: Int
    var charge: ChargeBackend
    var adapter: AdapterBackend
    var ftst: Bool
    var model: String

    var supportsChargeControl: Bool { charge != .unsupported }
    var supportsAdapterControl: Bool { adapter != .unsupported }

    static func parse(_ line: String) -> HelperCapabilities? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("OK ") else { return nil }
        var pairs: [String: String] = [:]
        for part in trimmed.dropFirst(3).split(separator: " ") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            pairs[String(kv[0])] = String(kv[1])
        }
        guard let fansStr = pairs["fans"], let fans = Int(fansStr), (0...8).contains(fans),
              let chargeStr = pairs["charge"], let charge = ChargeBackend(rawValue: chargeStr),
              let adapterStr = pairs["adapter"], let adapter = AdapterBackend(rawValue: adapterStr) else {
            return nil
        }
        let ftst = pairs["ftst"] == "1"
        let model = pairs["model"] ?? ""
        return HelperCapabilities(fans: fans, charge: charge, adapter: adapter, ftst: ftst, model: model)
    }
}
