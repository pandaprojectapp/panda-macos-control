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
        func hold(_ scheduled: LimitPeriod?, prev: LimitPeriod?, held: UUID? = nil, plugged: Bool = true) -> (period: LimitPeriod?, held: UUID?) {
            LimitPeriod.applyingHold(scheduled: scheduled, previous: prev, held: held, periods: [full, job], mainLimit: 50, pluggedIn: plugged)
        }
        precondition(hold(job, prev: full) == (full, full.id))              // 9:00 on the adapter: stay at 100%
        precondition(hold(job, prev: full, held: full.id) == (full, full.id)) // still plugged: keep holding
        precondition(hold(job, prev: full, held: full.id, plugged: false) == (job, nil)) // unplugged: schedule again
        precondition(hold(job, prev: full, plugged: false) == (job, nil))
        precondition(hold(nil, prev: full) == (full, full.id))              // main limit lower: hold too
        var low = full; low.limit = 40
        precondition(LimitPeriod.applyingHold(scheduled: job, previous: low, held: nil, periods: [low, job], mainLimit: 50, pluggedIn: true) == (job, nil)) // next is higher: just charge
        precondition(hold(full, prev: full, held: full.id) == (full, nil))  // the period itself runs again
        precondition(hold(full, prev: job) == (full, nil))                   // option off on the previous period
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
        print("Политика зарядки: тесты пройдены")
    }
}
