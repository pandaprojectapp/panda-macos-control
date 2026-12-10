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

        // Limit periods
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date { // 2026-11-30 is a Monday (weekday 2)
            cal.date(from: DateComponents(year: 2026, month: 11, day: 30 + day, hour: h, minute: m))!
        }
        var night = LimitPeriod(name: "Ночь", limit: 55, start: 23 * 60, end: 9 * 60, weekdays: [2]) // only Monday night
        precondition(!night.contains(at(0, 22, 59), calendar: cal) && night.contains(at(0, 23), calendar: cal))
        precondition(night.contains(at(1, 8, 59), calendar: cal) && !night.contains(at(1, 9), calendar: cal)) // Tuesday morning
        precondition(!night.contains(at(1, 23), calendar: cal) && !night.contains(at(0, 3), calendar: cal))
        night.weekdays = Set(1...7)
        let work = LimitPeriod(name: "День", limit: 80, start: 9 * 60, end: 18 * 60)
        let allDay = LimitPeriod(name: "Весь день", limit: 100, start: 0, end: 0, weekdays: [1])
        precondition(allDay.contains(at(6, 13), calendar: cal) && !allDay.contains(at(0, 13), calendar: cal))
        precondition(LimitPeriod.active([night, work], at: at(0, 12), calendar: cal)?.name == "День")
        precondition(LimitPeriod.active([night, work], at: at(0, 20), calendar: cal) == nil)
        var off = night; off.enabled = false
        precondition(LimitPeriod.active([off], at: at(0, 23, 30), calendar: cal) == nil)
        let change = LimitPeriod.nextChange([night, work], after: at(0, 12), calendar: cal)!
        precondition(change.date == at(0, 18) && change.period == nil)
        let change2 = LimitPeriod.nextChange([night, work], after: at(0, 18), calendar: cal)!
        precondition(change2.date == at(0, 23) && change2.period?.name == "Ночь")
        precondition(LimitPeriod.nextChange([], after: at(0, 12), calendar: cal) == nil)
        precondition(night.occurrenceEnd(after: at(0, 23, 30), calendar: cal) == at(1, 9)) // skip lasts until the morning
        precondition(night.occurrenceEnd(after: at(1, 3), calendar: cal) == at(1, 9))
        precondition(work.occurrenceEnd(after: at(0, 12), calendar: cal) == at(0, 18))
        precondition(LimitPeriod.overlaps([night, work]).isEmpty) // 23–9 and 9–18 only touch
        let lunch = LimitPeriod(name: "Обед", limit: 70, start: 12 * 60, end: 14 * 60, weekdays: [2])
        let o = LimitPeriod.overlaps([night, work, lunch])
        precondition(o[lunch.id] == ["День"] && o[work.id] == ["Обед"] && o[night.id] == nil)

        // Keep until unplugged
        var full = LimitPeriod(name: "Полная", limit: 100, start: 6 * 60, end: 9 * 60); full.keepUntilUnplugged = true
        let job = LimitPeriod(name: "Работа", limit: 60, start: 9 * 60, end: 23 * 60)
        func kept(prev: LimitPeriod?, now: LimitPeriod?, held: UUID? = nil, level: Int = 100, plugged: Bool = true, periods: [LimitPeriod]? = nil) -> UUID? {
            LimitPeriod.keptCharge(previous: prev, scheduled: now, held: held, periods: periods ?? [full, job],
                                   limit: now?.limit ?? 50, level: level, pluggedIn: plugged)
        }
        precondition(kept(prev: full, now: job) == full.id)                   // 9:00 on the adapter at 100%: keep it
        precondition(kept(prev: job, now: job, held: full.id) == full.id)    // later ticks: still kept
        precondition(kept(prev: job, now: job, held: full.id, plugged: false) == nil) // unplugged: over
        precondition(kept(prev: job, now: job, held: full.id, level: 60) == nil) // down to the new limit: over
        precondition(kept(prev: full, now: job, level: 55) == nil)            // nothing above the new limit to keep
        precondition(kept(prev: full, now: nil) == full.id)                   // main limit (50) is lower too
        var low = full; low.limit = 40
        precondition(kept(prev: low, now: job, periods: [low, job]) == nil)   // next is higher: just charge
        precondition(kept(prev: job, now: full) == nil)                       // option off on the previous period
        var fullOff = full; fullOff.enabled = false
        precondition(kept(prev: job, now: job, held: full.id, periods: [fullOff, job]) == nil) // period switched off
        let old = try! JSONDecoder().decode(LimitPeriod.self, from: #"{"name":"Старый","limit":55,"start":0,"end":60,"weekdays":[1]}"#.data(using: .utf8)!)
        precondition(old.name == "Старый" && !old.keepUntilUnplugged && old.enabled) // settings from 1.1.0 still load
        s.heatProtection = true; s.maxTemperature = 35
        precondition(d(40, temp: 36) == .init(limit: 40, discharge: false, paused: true, heatPaused: true))
        precondition(d(40, temp: 34, heat: true).heatPaused)    // 2 °C hysteresis
        precondition(!d(40, temp: 32.9, heat: true).heatPaused)
        precondition(d(40, temp: nil).limit == 60)
        precondition(d(30, step: .chargeFull).limit == 100)
        precondition(d(50, step: .dischargeLow).discharge && !d(10, step: .dischargeLow).discharge)
        s.enabled = false
        precondition(d(90).limit == 100)

        // Apple Silicon binary charge pause & CAPS parsing
        s.enabled = true; s.limit = 80; s.sailing = 5; s.heatProtection = false; s.autoDischarge = false
        precondition(!d(79).paused)
        precondition(d(80).paused)
        precondition(d(77, paused: true).paused)
        precondition(!d(75, paused: true).paused)

        let caps1 = HelperCapabilities.parse("OK fans=1 charge=none adapter=chie ftst=0 model=Mac17,2\n")
        precondition(caps1 == HelperCapabilities(fans: 1, charge: .unsupported, adapter: .chie, ftst: false, model: "Mac17,2"))
        precondition(caps1?.supportsChargeControl == false && caps1?.supportsAdapterControl == true)
        let caps2 = HelperCapabilities.parse("OK fans=2 charge=chte adapter=chie ftst=1 model=Mac16,6")
        precondition(caps2 == HelperCapabilities(fans: 2, charge: .chte, adapter: .chie, ftst: true, model: "Mac16,6"))
        precondition(caps2?.supportsChargeControl == true && caps2?.supportsAdapterControl == true)
        precondition(HelperCapabilities.parse("OK fans=1 charge=assertion adapter=chie ftst=0 model=Mac17,2") == nil)
        precondition(HelperCapabilities.parse("ERR request") == nil)
        precondition(HelperCapabilities.parse("OK fans=99 charge=none adapter=none") == nil)

        // CHIE / DisableInflow adapter-inhibit handling
        precondition(ChargePolicy.effectivelyPlugged(physicallyConnected: false, discharging: true))
        precondition(!ChargePolicy.effectivelyPlugged(physicallyConnected: false, discharging: false))
        var d50 = s; d50.limit = 50
        let chieStillAbove = ChargePolicy.decide(d50, mode: .discharge, step: nil, pauseLevel: nil, level: 61, temperature: 30,
                                                 pluggedIn: ChargePolicy.effectivelyPlugged(physicallyConnected: false, discharging: true),
                                                 wasPaused: false, wasHeatPaused: false)
        precondition(chieStillAbove.discharge)
        let chieReachedLimit = ChargePolicy.decide(d50, mode: .discharge, step: nil, pauseLevel: nil, level: 50, temperature: 30,
                                                   pluggedIn: ChargePolicy.effectivelyPlugged(physicallyConnected: false, discharging: true),
                                                   wasPaused: false, wasHeatPaused: false)
        precondition(!chieReachedLimit.discharge)

        var autoOnly = d50; autoOnly.autoDischarge = true
        let autoDecision = ChargePolicy.decide(autoOnly, mode: .normal, step: nil, pauseLevel: nil, level: 61, temperature: 30,
                                               pluggedIn: true, wasPaused: false, wasHeatPaused: false)
        precondition(autoDecision.discharge)
        precondition(!ChargePolicy.shouldDisableInflow(autoDecision, supportsChargeControl: false, explicitDischarge: false))
        precondition(ChargePolicy.shouldDisableInflow(autoDecision, supportsChargeControl: false, explicitDischarge: true))
        precondition(ChargePolicy.shouldDisableInflow(autoDecision, supportsChargeControl: true, explicitDischarge: false))

        print("Политика зарядки: тесты пройдены")
    }
}
