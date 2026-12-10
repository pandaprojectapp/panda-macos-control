import SwiftUI
import IOKit
import IOKit.pwr_mgt
import SMCReader

enum LowPowerMode: String, Codable, CaseIterable {
    case never, always, battery, adapter
    var title: String {
        switch self { case .never: "Никогда"; case .always: "Всегда"; case .battery: "От аккумулятора"; case .adapter: "От сети" }
    }
}

enum TaskAction: Codable, Hashable {
    case setLimit(Int), fullCharge, pause, resume, discharge, calibrate, blockSleep, allowSleep, lowPower(LowPowerMode)
    var title: String {
        switch self {
        case .setLimit(let n): "Лимит заряда \(n)%"
        case .fullCharge: "Полная зарядка"
        case .pause: "Приостановить зарядку"
        case .resume: "Обычный режим"
        case .discharge: "Разрядка до лимита"
        case .calibrate: "Калибровка"
        case .blockSleep: "Запретить сон"
        case .allowSleep: "Разрешить сон"
        case .lowPower(let m): "Энергосбережение: \(m.title)"
        }
    }
}

struct ScheduledTask: Codable, Identifiable, Hashable {
    var id = UUID()
    var enabled = true
    var hour = 8
    var minute = 0
    var weekdays: Set<Int> = Set(1...7) // Calendar weekday: 1 = воскресенье
    var action: TaskAction = .fullCharge
}

struct TaskRun: Codable, Identifiable, Equatable { var id = UUID(); let date: Date; let title: String; let result: String }

struct AppearanceSettings: Codable, Equatable {
    var showDockIcon = false
    var batteryInMenuBar = true
    var temperatureInMenuBar = true
    var openWindowAtLaunch = true
    var theme = 0 // 0 система, 1 светлая, 2 тёмная
}

struct BatteryFile: Codable, Equatable {
    var charge = ChargeSettings()
    var mode: ChargeMode = .normal
    var pauseLevel: Int?
    var calibration: CalibrationStep?
    var sleepBlocked = false
    var sleepResumeLevel = 20
    var sleepResumeOnUnplug = true
    var allowDisplaySleep = true
    var lockOnLidClose = false
    var muteWhenDisplayOff = false
    var highEnergyThreshold = 25.0
    var includeBackground = false
    var tasks: [ScheduledTask] = []
    var periods: [LimitPeriod] = []
    var periodSkip: PeriodSkip?
    /// A finished period kept on because the adapter is still connected ("держать до отключения адаптера").
    var heldPeriod: UUID?
    var history: [TaskRun] = []
    var runMissedTasks = false
    var lastScheduleCheck: Date?
    var appearance = AppearanceSettings()

    init() {}
    // Tolerant decoding: new fields never break an older settings file.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = BatteryFile()
        func v<T: Decodable>(_ k: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? fallback }
        charge = v(.charge, d.charge); mode = v(.mode, d.mode); pauseLevel = v(.pauseLevel, d.pauseLevel)
        calibration = v(.calibration, d.calibration); sleepBlocked = v(.sleepBlocked, d.sleepBlocked)
        sleepResumeLevel = v(.sleepResumeLevel, d.sleepResumeLevel); sleepResumeOnUnplug = v(.sleepResumeOnUnplug, d.sleepResumeOnUnplug)
        allowDisplaySleep = v(.allowDisplaySleep, d.allowDisplaySleep); lockOnLidClose = v(.lockOnLidClose, d.lockOnLidClose)
        muteWhenDisplayOff = v(.muteWhenDisplayOff, d.muteWhenDisplayOff); highEnergyThreshold = v(.highEnergyThreshold, d.highEnergyThreshold)
        includeBackground = v(.includeBackground, d.includeBackground); tasks = v(.tasks, d.tasks); periods = v(.periods, d.periods); periodSkip = v(.periodSkip, d.periodSkip); heldPeriod = v(.heldPeriod, d.heldPeriod); history = v(.history, d.history)
        runMissedTasks = v(.runMissedTasks, d.runMissedTasks); lastScheduleCheck = v(.lastScheduleCheck, d.lastScheduleCheck)
        appearance = v(.appearance, d.appearance)
    }
}

struct BatterySample: Identifiable { var id: Date { date }; let date: Date; let level: Int; let temperature: Double?; let watts: Double? }

enum Helper {
    static let version = "OK PandaFanControlHelper/8"
    static func request(_ command: String) -> String? { AppState.helperRequest(command) }
    /// Supports Apple Silicon (M1–M5+) and verified Intel MacBookPro16,1.
    static let supported: Bool = {
        #if arch(arm64)
        return BatterySnapshot.model.hasPrefix("Mac")
        #else
        return BatterySnapshot.model == "MacBookPro16,1"
        #endif
    }()
    static let unsupportedText = "Управление вентиляторами и зарядкой поддерживается на Apple Silicon (M1–M5) и MacBook Pro 16″ (2019, MacBookPro16,1). На этом Mac работает мониторинг: датчики, обороты, процессы и состояние аккумулятора."
}

@MainActor final class BatteryController: ObservableObject {
    @Published var file: BatteryFile { didSet { if file != oldFile { save() } } }
    @Published private(set) var battery: BatterySnapshot?
    @Published private(set) var smcLimit: Int?
    @Published private(set) var decision: ChargeDecision?
    @Published private(set) var helperReady = false
    /// Set after the first answer (or silence) from the helper, so nothing is locked or nagged about at launch.
    @Published private(set) var helperChecked = false
    /// Capabilities reported by the privileged helper via CAPS.
    @Published private(set) var capabilities: HelperCapabilities?
    /// True when the helper actively disconnects adapter inflow via SMC (CHIE / CH0I).
    @Published private(set) var helperInflowActive = false
    /// Fan, charge, sleep and low-power control need the helper: locked when it is missing, outdated or unsupported here.
    var helperMissing: Bool { !Helper.supported || (helperChecked && !helperReady) }
    var chargeControlSupported: Bool { capabilities?.supportsChargeControl ?? true }
    var adapterControlSupported: Bool { capabilities?.supportsAdapterControl ?? false }
    @Published private(set) var message: String?
    @Published private(set) var samples: [BatterySample] = []
    @Published private(set) var lowPowerBattery: Bool?
    @Published private(set) var lowPowerAdapter: Bool?
    /// The schedule window in force right now; nil = the main limit from "Лимит заряда".
    @Published private(set) var activePeriod: LimitPeriod?

    /// Charge settings after the schedule: an active window enables management with its own limit.
    var effectiveCharge: ChargeSettings {
        var s = file.charge
        if s.enabled, let activePeriod { s.limit = activePeriod.limit }
        if file.heldPeriod != nil { s.autoDischarge = false } // keeping the charge: no discharge down to the limit
        return s
    }
    /// The limit in force now, nil when charge management is off.
    var currentLimit: Int? { effectiveCharge.enabled ? effectiveCharge.limit : nil }
    private var oldFile: BatteryFile
    private var inflowAssertion: IOPMAssertionID = 0
    private var discharging: Bool { inflowAssertion != 0 || helperInflowActive }
    private var wasPlugged: Bool?
    private var assertion: IOPMAssertionID = 0
    private var assertionDisplay: Bool?
    private var mutedByUs = false
    private static let scheduleKey = "lastScheduleCheck"
    private var timer: Timer?
    private let queue = DispatchQueue(label: "panda.battery.helper")
    private var busy = false
    private var lastSentChargePaused: Bool?
    private var lastChargeSync = Date.distantPast
    private var lastSentInflowDisabled: Bool?
    private var lastInflowSync = Date.distantPast
    private let url: URL = {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/PandaFanControl", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("battery.json")
    }()

    init() {
        let loaded = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(BatteryFile.self, from: $0) } ?? BatteryFile()
        file = loaded; oldFile = loaded
        // The schedule cursor lives in UserDefaults: writing battery.json every tick would also redraw the window.
        if UserDefaults.standard.object(forKey: Self.scheduleKey) == nil { UserDefaults.standard.set(file.lastScheduleCheck ?? Date(), forKey: Self.scheduleKey) }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.screensSlept() } }
        center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.screensWoke() } }
        // While the Mac sleeps Panda cannot see the adapter being unplugged, so a kept charge ends with the sleep.
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.endKeptChargeAfterSleep() } }
        readLowPower()
        tick()
        // .common: keep ticking (and renewing helper leases) while a menu is open or the window is dragged.
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func endKeptChargeAfterSleep() {
        guard file.heldPeriod != nil else { return }
        file.heldPeriod = nil
        log("Mac проснулся", "удержание заряда снято — действует расписание")
        soon()
    }

    private func save() {
        oldFile = file
        do { try JSONEncoder().encode(file).write(to: url, options: .atomic) }
        catch { message = "Не удалось сохранить настройки аккумулятора: \(error.localizedDescription)" }
    }

    nonisolated static func readLimit() -> Int? {
        let c = Telemetry.shared; guard c != 0 else { return nil }
        var v = PandaSMCValue()
        guard panda_smc_read(c, Telemetry.code("BCLM"), &v), v.size == 1 else { return nil }
        return Int(v.bytes.0)
    }

    var stateTitle: String {
        guard let battery else { return "Нет данных" }
        if let step = file.calibration { return "Калибровка: \(step.title)" }
        if discharging { return "Разрядка" }
        if chargeControlSupported && decision?.heatPaused == true { return "Пауза из-за температуры" }
        if battery.charging == true { return "Зарядка" }
        if battery.pluggedIn, (!chargeControlSupported || (decision?.paused != true && file.mode != .pause)), (battery.batteryWatts ?? 0) < -1 {
            return "Адаптер \(battery.adapterWatts.map { "\($0) Вт " } ?? "")не покрывает потребление — аккумулятор расходуется"
        }
        if battery.pluggedIn { return (chargeControlSupported && (decision?.paused == true || file.mode == .pause)) ? "Зарядка приостановлена" : "Питание от сети" }
        return "Работа от аккумулятора"
    }

    // MARK: Loop

    func tick() {
        guard let b = BatterySnapshot.read(smcTemp: Telemetry.batteryTemperature()) else { battery = nil; return }
        battery = b
        smcLimit = Self.readLimit()
        if samples.last.map({ Date().timeIntervalSince($0.date) >= 30 }) ?? true { // 30 s: charts fill up quickly, 2880 points = 24 h
            samples.append(BatterySample(date: Date(), level: b.level, temperature: b.temperature, watts: b.batteryWatts))
            if samples.count > 2880 { samples.removeFirst(samples.count - 2880) }
        }
        let effectivelyPlugged = ChargePolicy.effectivelyPlugged(physicallyConnected: b.physicallyConnected, discharging: discharging)
        if let skip = file.periodSkip, skip.until <= Date() { file.periodSkip = nil }
        // The scheduler is part of charge management: with management off, periods do nothing.
        let scheduled = file.charge.enabled ? LimitPeriod.active(file.periods.filter { $0.id != file.periodSkip?.id }, at: Date()) : nil
        let held = file.charge.enabled
            ? LimitPeriod.keptCharge(previous: activePeriod, scheduled: scheduled, held: file.heldPeriod, periods: file.periods,
                                     limit: scheduled?.limit ?? file.charge.limit, level: b.level, pluggedIn: effectivelyPlugged)
            : nil
        if held != file.heldPeriod {
            if let id = held, let p = file.periods.first(where: { $0.id == id }) { log("Заряд после «\(p.name)» сохраняется", "до отключения адаптера") }
            else if !effectivelyPlugged { log("Адаптер отключён", "расписание продолжается") }
            else { log("Заряд опустился до лимита", "удержание закончилось") }
            file.heldPeriod = held
        }
        let period = scheduled
        if period?.id != activePeriod?.id { // log real switches only, not edits of the running period
            if let period { log("Период «\(period.name)»", "лимит \(period.limit)%") }
            else if let activePeriod { log("Период «\(activePeriod.name)» закончился", file.charge.enabled ? "лимит \(file.charge.limit)%" : "управление выключено") }
        }
        if period != activePeriod { activePeriod = period }
        advanceModes(b)
        runSchedule()
        let d = ChargePolicy.decide(effectiveCharge, mode: file.mode, step: file.calibration, pauseLevel: file.pauseLevel,
                                    level: b.level, controlLevel: b.controlLevel, temperature: b.temperature, pluggedIn: effectivelyPlugged,
                                    wasPaused: decision?.paused ?? false, wasHeatPaused: decision?.heatPaused ?? false)
        decision = d
        handleSleep(b, plugged: effectivelyPlugged)
        wasPlugged = effectivelyPlugged
        sync(d)
    }

    private func advanceModes(_ b: BatterySnapshot) {
        if let step = file.calibration {
            switch step {
            case .chargeFull where b.level >= 100: file.calibration = .dischargeLow
            case .dischargeLow where b.level <= 10: file.calibration = .rechargeFull
            case .rechargeFull where b.level >= 100: file.calibration = .dischargeToLimit
            case .dischargeToLimit where b.level <= effectiveCharge.limit:
                file.calibration = nil; file.charge.lastCalibration = Date(); log("Калибровка", "завершена")
            default: break
            }
            return
        }
        switch file.mode {
        case .fullCharge where b.level >= 100 && !b.physicallyConnected: file.mode = .normal
        case .discharge where b.level <= effectiveCharge.limit: file.mode = .normal
        default: break
        }
        let weeks = file.charge.calibrationWeeks
        if weeks > 0, b.physicallyConnected {
            if let last = file.charge.lastCalibration {
                if Date().timeIntervalSince(last) >= Double(weeks) * 7 * 86_400 { startCalibration() }
            } else { file.charge.lastCalibration = Date() }
        }
    }

    private var lastHelperCheck = Date.distantPast

    private func sync(_ d: ChargeDecision) {
        let currentCaps = capabilities
        let hasHelperAdapter = currentCaps?.adapter == .chie || currentCaps?.adapter == .ch0i
        let explicitDischarge = file.mode == .discharge || file.calibration != nil
        let wantsDischarge = ChargePolicy.shouldDisableInflow(d, supportsChargeControl: chargeControlSupported, explicitDischarge: explicitDischarge)
        if hasHelperAdapter {
            setInflowDisabled(false)
        } else if currentCaps != nil {
            setInflowDisabled(wantsDischarge)
        }

        let limit = smcLimit
        let blockSleep = file.sleepBlocked
        let now = Date()
        let prevChargePaused = lastSentChargePaused
        let prevInflowDisabled = lastSentInflowDisabled
        let chargeNeedSync: Bool = {
            guard let caps = currentCaps else { return helperReady }
            switch caps.charge {
            case .bclm: return limit != d.limit
            case .chte, .ch0b:
                return prevChargePaused != d.paused || (d.paused && now.timeIntervalSince(lastChargeSync) >= 20)
            case .unsupported: return false
            }
        }()
        let inflowNeedSync = hasHelperAdapter && (prevInflowDisabled != wantsDischarge || (wantsDischarge && now.timeIntervalSince(lastInflowSync) >= 10))
        let needed = (helperReady && currentCaps == nil) || chargeNeedSync || inflowNeedSync || blockSleep || now.timeIntervalSince(lastHelperCheck) >= 60
        guard Helper.supported, needed, !busy else { return }

        busy = true
        lastHelperCheck = now
        let lastChargeTime = lastChargeSync
        let lastInflowTime = lastInflowSync
        queue.async {
            let ready = Helper.request("PING") == Helper.version
            var caps = currentCaps
            var problems: [String] = []
            var sentCharge: Bool? = nil
            var sentInflow: Bool? = nil

            if ready {
                if caps == nil, let rawCaps = Helper.request("CAPS") {
                    caps = HelperCapabilities.parse(rawCaps)
                }
                if let caps {
                    switch caps.charge {
                    case .bclm:
                        if limit != d.limit, Helper.request("LIMIT \(d.limit)") != "OK limit" { problems.append("лимит не записан") }
                    case .chte, .ch0b:
                        if prevChargePaused != d.paused || (d.paused && now.timeIntervalSince(lastChargeTime) >= 20) {
                            if Helper.request("CHARGE \(d.paused ? 0 : 1)") == "OK charge" {
                                sentCharge = d.paused
                            } else {
                                problems.append("пауза зарядки не применена")
                            }
                        }
                    case .unsupported:
                        break
                    }
                    let allowInflowDisable = ChargePolicy.shouldDisableInflow(d, supportsChargeControl: caps.supportsChargeControl, explicitDischarge: explicitDischarge)
                    if caps.adapter == .chie || caps.adapter == .ch0i {
                        if prevInflowDisabled != allowInflowDisable || (allowInflowDisable && now.timeIntervalSince(lastInflowTime) >= 10) {
                            if Helper.request("INFLOW \(allowInflowDisable ? 0 : 1)") == "OK inflow" {
                                sentInflow = allowInflowDisable
                            } else if allowInflowDisable {
                                sentInflow = false
                                problems.append("разрядка от сети отклонена")
                            }
                        }
                    }
                }
                // Lease renewal: the helper re-enables sleep itself if the app stops answering.
                if blockSleep, Helper.request("SLEEPBLOCK 1") != "OK sleep" { problems.append("запрет сна не применён") }
            }
            DispatchQueue.main.async {
                self.busy = false
                self.helperReady = ready
                self.helperChecked = true
                if ready {
                    self.capabilities = caps
                    if let caps, !caps.supportsChargeControl, self.file.mode == .pause || self.file.mode == .fullCharge {
                        self.file.mode = .normal
                        self.file.pauseLevel = nil
                    }
                    if let sentCharge {
                        self.lastSentChargePaused = sentCharge
                        self.lastChargeSync = Date()
                    }
                    if let sentInflow {
                        self.lastSentInflowDisabled = sentInflow
                        self.lastInflowSync = Date()
                        self.helperInflowActive = sentInflow
                    }
                } else {
                    self.capabilities = nil
                    self.lastSentChargePaused = nil
                    self.lastSentInflowDisabled = nil
                    self.helperInflowActive = false
                }
                // A missing helper is shown by the banner under the window header, not as an error here.
                self.message = ready && !problems.isEmpty ? "Помощник: " + problems.joined(separator: ", ") + "." : nil
            }
        }
    }

    func shutdown() {
        setInflowDisabled(false)
        if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0; assertionDisplay = nil }
        guard helperReady else { return }
        if helperInflowActive || lastSentInflowDisabled == true { _ = Helper.request("INFLOW 1") }
        if lastSentChargePaused == true { _ = Helper.request("CHARGE 1") }
        if file.sleepBlocked { _ = Helper.request("SLEEPBLOCK 0") }
    }

    /// macOS's private "DisableInflow" assertion runs the Mac from the battery while the adapter stays plugged in.
    /// It belongs to this process, so macOS drops it automatically if Panda quits or crashes.
    private func setInflowDisabled(_ on: Bool) {
        if on, inflowAssertion == 0 {
            var id: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName("DisableInflow" as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Panda MacOS Control: discharging to limit" as CFString, &id) == kIOReturnSuccess {
                inflowAssertion = id
            } else { message = "macOS отклонила разрядку от сети." }
        } else if !on, inflowAssertion != 0 {
            IOPMAssertionRelease(inflowAssertion); inflowAssertion = 0
        }
    }

    // MARK: Actions

    func setMode(_ mode: ChargeMode) {
        if helperReady && !chargeControlSupported && (mode == .pause || mode == .fullCharge) {
            message = "Пауза и лимит зарядки на этом Mac управляются через «Системные настройки → Аккумулятор»."
            return
        }
        if helperReady && !chargeControlSupported && !adapterControlSupported && mode == .discharge {
            return
        }
        file.calibration = nil
        file.pauseLevel = mode == .pause ? battery?.controlLevel : nil
        file.mode = mode
        soon()
    }
    func startCalibration() { file.mode = .normal; file.calibration = .chargeFull; log("Калибровка", "запущена"); soon() }
    func stopCalibration() { file.calibration = nil; soon() }
    private func soon() { DispatchQueue.main.async { self.tick() } }

    func setSleepBlocked(_ on: Bool) {
        file.sleepBlocked = on
        if !on { queue.async { _ = Helper.request("SLEEPBLOCK 0") } }
        soon()
    }

    private func handleSleep(_ b: BatterySnapshot, plugged: Bool) {
        if file.sleepBlocked {
            let unplugged = wasPlugged == true && !plugged
            if (!plugged && b.level <= file.sleepResumeLevel) || (file.sleepResumeOnUnplug && unplugged) {
                if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
                assertionDisplay = nil
                setSleepBlocked(false); log("Сон", "снова разрешён автоматически"); return
            }
        }
        let wanted: Bool? = file.sleepBlocked ? file.allowDisplaySleep : nil
        guard wanted != assertionDisplay else { return }
        if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
        assertionDisplay = wanted
        guard let allowDisplay = wanted else { return }
        let type = allowDisplay ? kIOPMAssertionTypePreventUserIdleSystemSleep : kIOPMAssertionTypePreventUserIdleDisplaySleep
        IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Panda MacOS Control: sleep blocked" as CFString, &assertion)
    }

    private func screensSlept() {
        guard file.sleepBlocked else { return }
        if file.muteWhenDisplayOff, !Self.outputMuted() { Self.osascript("set volume with output muted"); mutedByUs = true }
        if file.lockOnLidClose, Self.clamshellClosed() { Self.lockScreen() }
    }
    private func screensWoke() {
        if mutedByUs { Self.osascript("set volume without output muted"); mutedByUs = false }
    }

    func setLowPower(_ mode: LowPowerMode) {
        let (b, a) = (mode == .always || mode == .battery, mode == .always || mode == .adapter)
        queue.async {
            let ok = Helper.request("LOWPOWER b \(b ? 1 : 0)") == "OK lowpower" && Helper.request("LOWPOWER c \(a ? 1 : 0)") == "OK lowpower"
            DispatchQueue.main.async {
                if !ok { self.message = "Не удалось изменить режим энергосбережения: нужен системный помощник." }
                self.readLowPower()
            }
        }
    }

    var lowPowerMode: LowPowerMode? {
        guard let b = lowPowerBattery, let a = lowPowerAdapter else { return nil }
        return b && a ? .always : b ? .battery : a ? .adapter : .never
    }

    func readLowPower() {
        let text = Self.run("/usr/bin/pmset", ["-g", "custom"]) ?? ""
        var section = ""
        for line in text.split(separator: "\n") {
            if line.hasSuffix(":") { section = String(line) }
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count == 2, parts[0] == "lowpowermode" else { continue }
            if section.hasPrefix("Battery") { lowPowerBattery = parts[1] == "1" }
            if section.hasPrefix("AC") { lowPowerAdapter = parts[1] == "1" }
        }
    }

    // MARK: Schedule

    /// What to do with a running schedule period when the main limit is changed by hand.
    enum LimitChoice { case editPeriod, skipPeriod, mainOnly }

    /// Changes the main limit and/or switches management; while a period is in force `how` decides its fate.
    /// `limit` nil keeps the value, `enabled` nil keeps the switch.
    func changeMain(limit: Int? = nil, enabled: Bool? = nil, how: LimitChoice) {
        let n = limit.map { min(100, max(20, $0)) }
        if how == .editPeriod, let p = activePeriod, let n, let i = file.periods.firstIndex(where: { $0.id == p.id }) {
            file.periods[i].limit = n
            log("Период «\(p.name)»", "лимит изменён на \(n)%")
            return soon()
        }
        if let n { file.charge.limit = n }
        if let enabled { file.charge.enabled = enabled }
        if how == .skipPeriod, let p = activePeriod, let until = p.occurrenceEnd(after: Date()) {
            if n != nil { file.charge.enabled = true } // "set N% now" means the main limit must work now
            file.periodSkip = PeriodSkip(id: p.id, until: until)
            log("Период «\(p.name)» пропущен", "до " + until.formatted(date: .omitted, time: .shortened))
        }
        soon()
    }

    /// The question shown when the main limit changes during a period: title and the three answers.
    func limitQuestion(limit n: Int) -> (title: String, choices: [(String, LimitChoice)])? {
        guard let p = activePeriod else { return nil }
        let end = p.occurrenceEnd(after: Date())?.formatted(date: .omitted, time: .shortened) ?? "конца периода"
        let title = "Сейчас действует расписание «\(p.name)» — \(p.limit)% (до \(end))"
        return (title, [("Изменить «\(p.name)» на \(n)%", .editPeriod),
                        ("Включить \(n)% сейчас, «\(p.name)» пропустить до \(end)", .skipPeriod),
                        ("Только основной лимит \(n)% — он заработает в \(end)", .mainOnly)])
    }

    func resumeSkippedPeriod() { file.periodSkip = nil; soon() }

    /// `byHand`: a command from the user (menu, Shortcuts, Terminal) overrides a running period until it ends;
    /// a scheduled action only changes the main limit and leaves the periods alone.
    func perform(_ action: TaskAction, byHand: Bool = true) -> String {
        switch action {
        case .setLimit(let n): changeMain(limit: n, enabled: true, how: byHand ? .skipPeriod : .mainOnly); setMode(.normal)
        case .fullCharge:
            if helperReady && !chargeControlSupported { return "недоступно на этом Mac" }
            setMode(.fullCharge)
        case .pause:
            if helperReady && !chargeControlSupported { return "недоступно на этом Mac" }
            setMode(.pause)
        case .resume: setMode(.normal)
        case .discharge: setMode(.discharge)
        case .calibrate: startCalibration()
        case .blockSleep: setSleepBlocked(true)
        case .allowSleep: setSleepBlocked(false)
        case .lowPower(let m): setLowPower(m)
        }
        return "выполнено"
    }

    private func runSchedule() {
        let now = Date(), since = UserDefaults.standard.object(forKey: Self.scheduleKey) as? Date ?? now
        UserDefaults.standard.set(now, forKey: Self.scheduleKey)
        guard now > since, file.charge.enabled else { return } // the cursor still moves, so nothing fires late on re-enable
        let calendar = Calendar.current
        for task in file.tasks where task.enabled {
            var cursor = since
            var due: Date?
            while let next = calendar.nextDate(after: cursor, matching: DateComponents(hour: task.hour, minute: task.minute), matchingPolicy: .nextTime), next <= now {
                if task.weekdays.contains(calendar.component(.weekday, from: next)) { due = next }
                cursor = next
            }
            guard let due else { continue }
            if now.timeIntervalSince(due) <= 180 || file.runMissedTasks { log(task.action.title, perform(task.action, byHand: false)) }
            else { log(task.action.title, "пропущено") }
        }
    }

    private func log(_ title: String, _ result: String) {
        file.history.insert(TaskRun(date: Date(), title: title, result: result), at: 0)
        if file.history.count > 100 { file.history.removeLast(file.history.count - 100) }
    }

    // MARK: URL scheme / Shortcuts

    func handle(_ url: URL) {
        let parts = ([url.host ?? ""] + url.pathComponents.filter { $0 != "/" }).filter { !$0.isEmpty }
        guard !parts.isEmpty else { return } // bare "pandacontrol://" just brings the app forward
        let action: TaskAction?
        switch parts.first {
        case "full-charge": action = .fullCharge
        case "pause": action = .pause
        case "resume": action = .resume
        case "discharge": action = .discharge
        case "calibrate": action = .calibrate
        case "limit": action = parts.count > 1 ? Int(parts[1]).map(TaskAction.setLimit) : nil
        case "sleep": action = parts.count > 1 ? (parts[1] == "block" ? .blockSleep : parts[1] == "allow" ? .allowSleep : nil) : nil
        case "lowpower": action = parts.count > 1 ? LowPowerMode(rawValue: parts[1]).map(TaskAction.lowPower) : nil
        default: action = nil
        }
        if let action { log(action.title, perform(action)) } else { message = "Неизвестная команда: \(url.absoluteString)" }
    }

    // MARK: Helper installation

    func installHelper(completion: @escaping (String?) -> Void) {
        guard Helper.supported else { return completion(Helper.unsupportedText) }
        let contents = Bundle.main.bundleURL.appendingPathComponent("Contents")
        let binary = contents.appendingPathComponent("Library/PrivilegedHelperTools/local.pandafancontrol.helper").path
        let plist = contents.appendingPathComponent("Resources/local.pandafancontrol.helper.plist").path
        guard FileManager.default.fileExists(atPath: binary), FileManager.default.fileExists(atPath: plist) else { return completion("Помощник не найден внутри приложения — пересоберите build.sh.") }
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = [
            "/bin/launchctl bootout system/local.pandafancontrol.helper 2>/dev/null; true",
            "/usr/bin/install -o root -g wheel -m 755 \(q(binary)) /Library/PrivilegedHelperTools/local.pandafancontrol.helper",
            "/usr/bin/install -o root -g wheel -m 644 \(q(plist)) /Library/LaunchDaemons/local.pandafancontrol.helper.plist",
            "/bin/launchctl bootstrap system /Library/LaunchDaemons/local.pandafancontrol.helper.plist",
        ].joined(separator: " && ")
        let apple = "do shell script \"" + script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\" with administrator privileges"
        DispatchQueue.global().async {
            let output = Self.run("/usr/bin/osascript", ["-e", apple], includeErrors: true)
            Thread.sleep(forTimeInterval: 1)
            let ok = Helper.request("PING") == Helper.version
            DispatchQueue.main.async {
                completion(ok ? nil : "Помощник не запустился. \(output ?? "")")
                self.tick()
            }
        }
    }

    // MARK: System glue

    nonisolated static func run(_ path: String, _ args: [String], includeErrors: Bool = false) -> String? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        p.standardOutput = pipe; p.standardError = includeErrors ? pipe : FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return p.terminationStatus == 0 || includeErrors ? text : nil
    }
    private static func osascript(_ source: String) { _ = run("/usr/bin/osascript", ["-e", source]) }
    private static func outputMuted() -> Bool { run("/usr/bin/osascript", ["-e", "output muted of (get volume settings)"]) == "true" }
    private static func clamshellClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool ?? false
    }
    private static func lockScreen() {
        // shortcut: private login.framework symbol, the same one the Control Center lock button uses; replace if Apple removes it.
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
              let symbol = dlsym(handle, "SACLockScreenImmediate") else { return }
        typealias Lock = @convention(c) () -> Int32
        _ = unsafeBitCast(symbol, to: Lock.self)()
    }
}

/// Command line entry point used by Shortcuts' “Run Shell Script” and the Terminal.
enum BatteryCLI {
    static func run(_ args: [String]) -> Int32 {
        guard let command = args.first else { return usage() }
        switch command {
        case "get-level":
            guard let b = BatterySnapshot.read() else { return fail("Аккумулятор недоступен") }
            print(b.level)
        case "get-limit":
            guard let limit = BatteryController.readLimit() else { return fail("Не удалось прочитать лимит из SMC") }
            print(limit)
        case "get-temp":
            guard let t = BatterySnapshot.read(smcTemp: Telemetry.batteryTemperature())?.temperature else { return fail("Температура недоступна") }
            print(String(format: "%.1f", t))
        case "get-state":
            guard let b = BatterySnapshot.read() else { return fail("Аккумулятор недоступен") }
            print(b.charging == true ? "Зарядка" : b.pluggedIn ? "Питание от сети, зарядка не идёт" : "Разрядка")
        case "full-charge", "pause", "resume", "discharge", "calibrate", "limit", "sleep", "lowpower":
            guard let url = URL(string: "pandacontrol://" + args.joined(separator: "/")) else { return usage() }
            // The running app owns the charge policy; the URL launches it if needed.
            guard NSWorkspace.shared.open(url) else { return fail("Не удалось передать команду в Panda MacOS Control") }
        default: return usage()
        }
        return 0
    }
    private static func usage() -> Int32 {
        fail("Использование: --battery get-level|get-limit|get-temp|get-state|full-charge|pause|resume|discharge|calibrate|limit N|sleep block|allow|lowpower never|always|battery|adapter")
    }
    private static func fail(_ text: String) -> Int32 { FileHandle.standardError.write(Data((text + "\n").utf8)); return 1 }
}
