import SwiftUI
import ServiceManagement
import Combine
import Darwin

@MainActor
final class AppState: ObservableObject {
    @Published var snapshot = Snapshot()
    @Published var presets: [Preset] = []
    @Published var selectedPreset: UUID? { didSet { profileHint = nil } }
    @Published var selectedSensorID: String?
    @Published var error: String?
    @Published var selectedPanel: DashboardPanel = .overview
    @Published private(set) var restoring = false
    @Published private(set) var recoveryMessage: String?
    private(set) var recoveryDetails: String?

    var hasFans: Bool { !snapshot.fans.isEmpty }
    var automaticConfirmed: Bool {
        hasFans && snapshot.fans.allSatisfy(\.isAutomatic)
    }
    var manualConfirmed: Bool {
        hasFans && snapshot.fans.allSatisfy(\.isManual)
    }
    var fanTargets: [Int: Int]? {
        guard var preset = presets.first(where: { $0.id == selectedPreset }),
              let sensorID = preset.sensorID ?? selectedSensorID,
              let temperature = snapshot.sensors.first(where: { $0.id == sensorID })?.temperature else { return nil }
        preset.sensorID = sensorID
        return FanTargets.rpm(for: preset, temperature: temperature, fans: snapshot.fans, starts: handoverSpeeds)
    }
    private let store = PresetStore.local
    /// While a profile is on: true when the temperature is below its "От" and macOS drives the fans itself.
    @Published private(set) var handedToMacOS = false
    /// The fans' speeds when the profile took over from macOS; the profile's curve starts there.
    private var handoverSpeeds: [Int: Int] = [:]
    private var timer: Timer?

    init() {
        do {
            presets = try store.load()
            selectedPreset = presets.first?.id
        } catch let e { error = "Не удалось прочитать пресеты: \(e.localizedDescription)" }
        refresh()
        // Switch the remembered profile back on after a restart; the delay gives the helper time to start at login.
        if let id = UserDefaults.standard.string(forKey: Self.rememberedKey).flatMap(UUID.init(uuidString:)), presets.contains(where: { $0.id == id }) {
            selectedPreset = id
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, self.activeProfile == nil, self.hasFans else { return }
                self.refresh()
                self.applyProfile()
            }
        }
        // .common: a default-mode timer stops while a menu is open, the fan lease would expire and fans fall back to macOS.
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refresh() {
        snapshot = Telemetry.read()
        if selectedSensorID == nil { selectedSensorID = snapshot.activeSensor ?? snapshot.sensors.first?.id }
    }

    @Published private(set) var applying = false
    /// Background lease renewals every tick; kept out of `applying` so the UI does not flicker.
    private var renewing = false
    /// Remembered across restarts: a profile the user switched on stays on until they return control to macOS.
    @Published private(set) var activeProfile: Preset? {
        didSet { if let activeProfile { UserDefaults.standard.set(activeProfile.id.uuidString, forKey: Self.rememberedKey) } }
    }
    private static let rememberedKey = "activeProfileID"

    nonisolated static func helperRequest(_ command: String) -> String? {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var one: Int32 = 1
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one))) == 0,
              setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0 else { return nil }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array("/var/run/pandafancontrol.sock".utf8) + [0]
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        var uid: uid_t = 1
        var gid: gid_t = 1
        guard connected == 0, getpeereid(fd, &uid, &gid) == 0, uid == 0 else { return nil }
        let data = Data((command + "\n").utf8)
        guard data.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == data.count else { return nil }
        var bytes: [UInt8] = []
        while bytes.count < 256 {
            var byte: UInt8 = 0
            guard read(fd, &byte, 1) == 1 else { return nil }
            if byte == 10 { return String(bytes: bytes, encoding: .utf8) }
            bytes.append(byte)
        }
        return nil
    }

    private func targets(for profile: Preset) -> [Int: Int]? {
        guard let key = profile.sensorID, let temp = snapshot.sensors.first(where: { $0.id == key })?.temperature else { return nil }
        return FanTargets.rpm(for: profile, temperature: temp, fans: snapshot.fans, starts: handoverSpeeds)
    }

    private func temperature(for profile: Preset) -> Double? {
        profile.sensorID.flatMap { key in snapshot.sensors.first { $0.id == key }?.temperature }
    }

    /// Remember what macOS is doing right now, so the profile continues from there.
    private func recordHandover() {
        handoverSpeeds = Dictionary(uniqueKeysWithValues: snapshot.fans.compactMap { fan in fan.rpm.map { (fan.id, $0) } })
    }

    /// Below "От": give the fans back to macOS while the profile stays on and takes over again when it gets hot.
    private func handToMacOS(_ profile: Preset) {
        guard !applying, !renewing, !restoring else { return }
        renewing = true
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = Self.helperRequest("PING") == Helper.version && Self.helperRequest("RESTORE") == "OK restored"
            DispatchQueue.main.async {
                self.renewing = false
                guard self.activeProfile != nil else { return } // the user switched the profile off meanwhile
                self.refresh()
                if ok && self.automaticConfirmed {
                    self.handedToMacOS = true
                    self.error = nil
                    self.recoveryMessage = self.handoverMessage(profile)
                } else {
                    self.error = "Не удалось передать вентиляторы macOS ниже «От» — профиль продолжает управлять ими."
                }
            }
        }
    }

    private func handoverMessage(_ profile: Preset) -> String {
        "Активен профиль: \(profile.name). Ниже \(Int(profile.minimumTemperature)) °C вентиляторами управляет macOS."
    }

    func applyProfile() {
        guard !applying, !restoring, hasFans, var profile = presets.first(where: { $0.id == selectedPreset }) else { return }
        profile.sensorID = profile.sensorID ?? selectedSensorID
        recordHandover()
        // Already below "От": the profile is on, but macOS keeps the fans until it gets hotter.
        if let t = temperature(for: profile), FanCurve.owner(temperature: t, from: profile.minimumTemperature, hysteresis: profile.hysteresis, current: .macOS) == .macOS, automaticConfirmed {
            activeProfile = profile
            handedToMacOS = true
            error = nil
            recoveryMessage = handoverMessage(profile)
            return
        }
        sendProfile(profile, renewal: false)
    }

    /// `takeover`: a background APPLY that takes the fans back from macOS above "От" without the UI's busy state.
    private func sendProfile(_ profile: Preset, renewal: Bool, takeover: Bool = false) {
        guard !applying, !renewing, !restoring else { return }
        let orderedFans = snapshot.fans.sorted { $0.id < $1.id }
        guard let targets = targets(for: profile), !orderedFans.isEmpty else {
            if renewal { return } // a sensor read failed for one tick (e.g. right after wake): try again on the next one
            activeProfile = nil
            error = "Нет данных выбранного датчика или вентиляторы не обнаружены."
            return
        }
        let values = orderedFans.compactMap { targets[$0.id] }
        guard values.count == orderedFans.count else {
            if renewal { return } // a sensor read failed for one tick (e.g. right after wake): try again on the next one
            activeProfile = nil
            error = "Нет данных выбранного датчика или диапазон профиля неверен."
            return
        }
        if renewal { renewing = true } else { applying = true }
        let command = "\(renewal && !takeover ? "UPDATE" : "APPLY") " + values.map(String.init).joined(separator: " ")
        let profile = profile
        DispatchQueue.global(qos: .userInitiated).async {
            let version = Self.helperRequest("PING")
            let compatible = version == Helper.version
            let result = compatible ? Self.helperRequest(command) : nil
            DispatchQueue.main.async {
                self.applying = false
                self.renewing = false
                // The user returned control to macOS while this renewal was in flight.
                if renewal && self.activeProfile == nil { return }
                self.refresh()
                if result == "OK profile", self.manualConfirmed {
                    if renewal, self.error != nil { self.error = nil } // a retried renewal went through
                    if takeover { self.handedToMacOS = false; self.recoveryMessage = "Активен профиль: \(profile.name)" }
                    if !renewal {
                        self.handedToMacOS = false
                        self.activeProfile = profile
                        self.error = nil
                        self.recoveryMessage = "Активен профиль: \(profile.name)"
                    }
                } else if renewal, result == "ERR lease-expired" || result == "OK profile", self.automaticConfirmed {
                    // The lease ran out while the Mac slept (the reply may even predate the sleep) and the helper gave
                    // the fans to macOS: keep the profile on, it takes them back on the next tick if it is hot enough.
                    self.handedToMacOS = true
                    self.error = nil
                    self.recoveryMessage = self.handoverMessage(profile)
                } else {
                    let reason: String
                    if !compatible {
                        reason = !Helper.supported ? Helper.unsupportedText : version == nil ? "Системный помощник не отвечает." : "Версии приложения и системного помощника не совпадают."
                    } else if result == "ERR lease-expired" {
                        reason = "Срок управления профилем истёк."
                    } else {
                        reason = "Системный помощник не подтвердил профиль" + (result.map { " (\($0))" } ?? " (нет ответа)") + "."
                    }
                    self.error = reason + (self.automaticConfirmed ? " Управление вентиляторами у macOS." : " Возврат в режим macOS не подтверждён.")
                    if renewal {
                        // Background failure (helper busy after wake, a lost reply): keep the profile on and retry next tick.
                        // The helper's own lease hands the fans to macOS meanwhile, so nothing is left unattended.
                        self.handedToMacOS = self.automaticConfirmed
                        self.error! += " Повторяю попытку."
                        return
                    }
                    self.activeProfile = nil
                    self.handedToMacOS = false
                    self.recoveryMessage = nil
                }
            }
        }
    }

    private func runPrivileged(_ arguments: [String], completion: @escaping (Int32, String) -> Void) {
        let executable = Bundle.main.executableURL?.path ?? ""
        let command = ([executable] + arguments).map(Self.shellQuote).joined(separator: " ")
        let script = "do shell script \(Self.appleQuote(command)) with administrator privileges"
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            process.standardOutput = output
            process.standardError = output
            do {
                try process.run()
                let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                DispatchQueue.main.async { completion(process.terminationStatus, text.trimmingCharacters(in: .whitespacesAndNewlines)) }
            } catch {
                DispatchQueue.main.async { completion(-1, error.localizedDescription) }
            }
        }
    }

    /// Set by the window: with no window and no profile only the menu bar needs data, every third tick is enough.
    var windowVisible = true
    private var idleTicks = 0

    private var lastResumeCheck = Date.distantPast

    /// The remembered profile could not start (helper missing or outdated at launch, e.g. right after an update):
    /// every 30 s ask the helper, and switch the profile back on as soon as the right version answers.
    private func resumeRemembered() {
        guard !applying, !restoring, !renewing, hasFans, Date().timeIntervalSince(lastResumeCheck) >= 30,
              let id = UserDefaults.standard.string(forKey: Self.rememberedKey).flatMap(UUID.init(uuidString:)),
              presets.contains(where: { $0.id == id }) else { return }
        lastResumeCheck = Date()
        DispatchQueue.global(qos: .utility).async {
            guard Self.helperRequest("PING") == Helper.version else { return }
            DispatchQueue.main.async {
                // The user may have switched a profile on or returned the fans to macOS meanwhile.
                guard self.activeProfile == nil, UserDefaults.standard.string(forKey: Self.rememberedKey) == id.uuidString else { return }
                self.selectedPreset = id
                self.applyProfile()
            }
        }
    }

    private func tick() {
        if !windowVisible && activeProfile == nil {
            idleTicks += 1
            guard idleTicks % 3 == 0 else { return }
        }
        refresh()
        if activeProfile == nil { resumeRemembered() }
        guard let active = activeProfile, hasFans else { return }
        // Renew with the preset's current values so edits to an active profile take effect.
        var current = presets.first { $0.id == active.id && $0.valid } ?? active
        current.sensorID = current.sensorID ?? active.sensorID ?? selectedSensorID
        if current != active { activeProfile = current } // avoid a full window redraw every tick
        guard let t = temperature(for: current) else { return sendProfile(current, renewal: true) }
        let owner = FanCurve.owner(temperature: t, from: current.minimumTemperature, hysteresis: current.hysteresis,
                                   current: handedToMacOS ? .macOS : .profile)
        switch (owner, handedToMacOS) {
        case (.macOS, true): break // macOS drives the fans; nothing to renew
        case (.macOS, false): handToMacOS(current)
        case (.profile, true): recordHandover(); sendProfile(current, renewal: true, takeover: true)
        case (.profile, false): sendProfile(current, renewal: true)
        }
    }

    func restoreAutomatic() {
        guard !applying else { return }
        activeProfile = nil
        UserDefaults.standard.removeObject(forKey: Self.rememberedKey)
        handedToMacOS = false
        guard hasFans, !restoring else { return }
        restoring = true
        recoveryMessage = nil
        recoveryDetails = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let response = Self.helperRequest("PING") == Helper.version ? Self.helperRequest("RESTORE") : nil
            DispatchQueue.main.async {
                self.refresh()
                if self.automaticConfirmed {
                    self.restoring = false
                    self.error = nil
                    self.recoveryMessage = "Управление вентиляторами у macOS."
                } else {
                    self.finishRecovery(response)
                }
            }
        }
    }

    private func finishRecovery(_ response: String?) {
        runPrivileged(["--fan-restore"]) { [weak self] code, output in
            guard let self else { return }
            self.refresh()
            self.restoring = false
            if self.automaticConfirmed {
                self.error = nil
                self.recoveryMessage = "Управление вентиляторами у macOS."
            } else {
                self.recoveryMessage = "Автоматический режим не подтверждён. Не запускайте нагрузку."
                self.recoveryDetails = output.isEmpty ? (response ?? "Код завершения: \(code)") : output
            }
        }
    }

    func shutdown() {
        guard activeProfile != nil && !handedToMacOS && hasFans else { return }
        _ = Self.helperRequest("RESTORE")
    }

    func clearError() { error = nil }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleQuote(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    func addPreset() {
        let mins = snapshot.fans.isEmpty ? [2000] : snapshot.fans.map { $0.minimum ?? 2000 }
        let p = Preset(id: UUID(), name: "Новый пресет", sensorID: selectedSensorID, minimums: mins)
        presets.append(p); selectedPreset = p.id; save()
    }

    func deleteSelected() {
        guard let id = selectedPreset else { return }
        presets.removeAll { $0.id == id }
        selectedPreset = presets.first?.id
        save()
    }

    /// Shown under the profile editor when an edit was rejected.
    @Published private(set) var profileHint: String?

    /// Invalid edits are rejected outright, so memory, disk and the running profile never disagree.
    @discardableResult
    func update(_ preset: Preset) -> Bool {
        guard let i = presets.firstIndex(where: { $0.id == preset.id }) else { return false }
        guard preset.valid else { profileHint = preset.problem; return false }
        profileHint = nil
        presets[i] = preset
        error = nil
        save()
        return true
    }

    func save() {
        guard presets.allSatisfy(\.valid) else { return }
        do { try store.save(presets) } catch let e { error = "Не удалось сохранить пресеты: \(e.localizedDescription)" }
    }

    func selectedBinding() -> Binding<Preset>? {
        guard let id = selectedPreset, let i = presets.firstIndex(where: { $0.id == id }) else { return nil }
        return Binding(get: { self.presets[i] }, set: { self.presets[i] = $0 })
    }
}

/// Login-item state, read once: SMAppService.status is a synchronous XPC call and was being hit on every redraw.
@MainActor final class LoginItem: ObservableObject {
    static let shared = LoginItem()
    @Published private(set) var enabled = SMAppService.mainApp.status == .enabled
    func set(_ on: Bool) {
        _ = try? (on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister())
        enabled = SMAppService.mainApp.status == .enabled
    }
}

enum DashboardPanel: String, CaseIterable {
    case overview = "Охлаждение", processes = "Диспетчер задач", battery = "Батарея и питание"
    var icon: String { self == .overview ? "fan.fill" : self == .processes ? "chart.bar.xaxis" : "battery.75" }
}

@main enum PandaFanControlEntry {
    @MainActor static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "--monitor-status" {
            guard let sample = SystemMonitor.read(), let cpu = sample.cpu, let memory = sample.memory else {
                print("Нет данных монитора системы.")
                exit(1)
            }
            print("CPU: \(cpu)% · \(memory) · процессов: \(sample.processes.count)")
            for row in sample.processes.prefix(5) { print("\(row.id)\t\(row.cpu)%\t\(row.memory)\t\(row.name)") }
            if let battery = BatterySnapshot.read(smcTemp: Telemetry.batteryTemperature()) {
                print("Аккумулятор: \(battery.level)% · адаптер: \(battery.pluggedIn) · зарядка: \(battery.charging.map(String.init) ?? "—")")
            } else { print("Аккумулятор недоступен") }
            return
        }
        if args.first == "--battery" { exit(BatteryCLI.run(Array(args.dropFirst()))) }
        if args.first == "--fan-status" { exit(FanTrial.status()) }
        if args.first == "--fan-restore" { exit(FanTrial.restoreAutomatic()) }
        let app = NSApplication.shared
        let coordinator = DesktopCoordinator()
        app.delegate = coordinator
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(coordinator) { app.run() }
    }
}

@MainActor final class DesktopCoordinator: NSObject, NSApplicationDelegate {
    private let state = AppState()
    private let battery = BatteryController()
    private var window: NSWindow?
    private var statusItem: NSStatusItem?
    private var observation: AnyCancellable?

    private var launchedAtLogin = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // The launch Apple event is only readable here; login items carry keyAELaunchedAsLogInItem.
        let event = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: 59)
        statusItem = item
        item.button?.target = self
        item.button?.action = #selector(statusClicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        observation = state.objectWillChange.merge(with: battery.objectWillChange).sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateStatus() }
        }
        updateStatus()
        if battery.file.appearance.openWindowAtLaunch && !launchedAtLogin { showWindow() } else { state.windowVisible = false }
    }

    func applicationWillTerminate(_ notification: Notification) {
        state.shutdown()
        battery.shutdown()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "pandacontrol" { battery.handle(url) }
    }

    private var lastStatus = ""

    private func updateStatus() {
        let look = battery.file.appearance
        let key = state.presets.first { $0.id == state.selectedPreset }?.sensorID ?? state.selectedSensorID
        let sensor = state.snapshot.sensors.first { $0.id == key }
        var parts: [String] = []
        if look.temperatureInMenuBar { parts.append(sensor.map { String(format: "%.0f°", $0.temperature) } ?? "—") }
        if look.batteryInMenuBar, let level = battery.battery?.level { parts.append("\(level)%") }
        let charger = battery.battery?.adapterProblem
        let signature = "\(parts)|\(charger ?? "")|\(sensor?.name ?? "")|\(battery.battery?.level ?? -1)|\(battery.stateTitle)|\(look.showDockIcon)|\(look.theme)"
        guard signature != lastStatus else { return } // several publishes per tick, one menu bar redraw
        lastStatus = signature
        let button = statusItem?.button
        if charger != nil {
            // An orange triangle instead of the usual icon: the charger cannot power this Mac properly.
            button?.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Неподходящая зарядка")?
                .withSymbolConfiguration(.init(paletteColors: [.white, .systemOrange]))
        } else {
            button?.image = NSImage(systemSymbolName: look.temperatureInMenuBar || parts.isEmpty ? "thermometer.medium" : "battery.75", accessibilityDescription: "Panda MacOS Control")
        }
        button?.imagePosition = .imageLeading
        button?.attributedTitle = NSAttributedString(string: parts.isEmpty ? "" : " " + parts.joined(separator: " · "), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)])
        statusItem?.length = NSStatusItem.variableLength
        button?.toolTip = [charger, sensor?.name, battery.battery.map { "Аккумулятор: \($0.level)%, \(battery.stateTitle)" }].compactMap { $0 }.joined(separator: "\n")
        let policy: NSApplication.ActivationPolicy = look.showDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        let appearance: NSAppearance? = look.theme == 1 ? NSAppearance(named: .aqua) : look.theme == 2 ? NSAppearance(named: .darkAqua) : nil
        if NSApp.appearance != appearance { NSApp.appearance = appearance }
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        guard event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true else {
            showWindow(); return
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        if battery.helperMissing {
            let item = menu.addItem(withTitle: Helper.supported ? "Нужен системный помощник — открыть Panda…" : "На этом Mac доступен только мониторинг", action: #selector(openWindowFromMenu), keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: "exclamationmark.shield.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(paletteColors: [.systemOrange]))
            menu.addItem(.separator())
        }
        let profileTitle = state.activeProfile.map { "Профиль: \($0.name)" } ?? "Профиль: Авто (macOS)"
        let profiles = NSMenuItem(title: profileTitle, action: nil, keyEquivalent: "")
        let choices = NSMenu()
        profiles.submenu = choices
        menu.addItem(profiles)
        let autoItem = choices.addItem(withTitle: "Авто (macOS)", action: #selector(restoreAutoFromMenu), keyEquivalent: "")
        autoItem.target = self
        autoItem.state = state.activeProfile == nil ? .on : .off
        autoItem.isEnabled = state.hasFans && !battery.helperMissing
        if state.presets.isEmpty {
            choices.addItem(.separator())
            choices.addItem(withTitle: "Нет сохранённых профилей", action: nil, keyEquivalent: "")
        } else {
            choices.addItem(.separator())
            for preset in state.presets {
                let item = choices.addItem(withTitle: preset.name, action: #selector(selectProfile(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = preset.id.uuidString
                item.state = preset.id == state.activeProfile?.id ? .on : .off
                item.isEnabled = state.hasFans && !battery.helperMissing
            }
        }
        menu.addItem(.separator())
        let level = battery.battery.map { "\($0.level)% · " } ?? ""
        menu.addItem(withTitle: "Аккумулятор: \(level)\(battery.stateTitle)", action: nil, keyEquivalent: "")
        if let charger = battery.battery?.adapterProblem {
            let warning = menu.addItem(withTitle: "Неподходящая зарядка", action: nil, keyEquivalent: "")
            warning.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [.white, .systemOrange]))
            warning.toolTip = charger
        }
        let chargeUnsupported = battery.helperReady && !battery.chargeControlSupported
        let limitHeading = chargeUnsupported ? "Цель разрядки" : "Лимит заряда"
        let limits = NSMenuItem(title: battery.activePeriod.map { "\(limitHeading): \($0.limit)% (\($0.name))" } ?? "\(limitHeading): \(battery.file.charge.limit)%", action: nil, keyEquivalent: "")
        let limitMenu = NSMenu()
        for value in [50, 60, 70, 80, 90, 100] {
            let item = limitMenu.addItem(withTitle: "\(value)%", action: #selector(setLimit(_:)), keyEquivalent: "")
            item.target = self; item.tag = value; item.state = value == battery.file.charge.limit ? .on : .off
        }
        limits.submenu = limitMenu
        limits.isEnabled = !battery.helperMissing && (!chargeUnsupported || battery.adapterControlSupported)
        menu.addItem(limits)
        for (title, mode) in [("Полная зарядка", ChargeMode.fullCharge), ("Приостановить зарядку", .pause), ("Разрядить до лимита", .discharge), ("Обычный режим", .normal)] {
            let item = menu.addItem(withTitle: title, action: #selector(setChargeMode(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = mode.rawValue; item.state = battery.file.mode == mode ? .on : .off
            switch mode {
            case .fullCharge, .pause: item.isEnabled = !battery.helperMissing && !chargeUnsupported
            case .discharge: item.isEnabled = !battery.helperMissing && (!chargeUnsupported || battery.adapterControlSupported)
            case .normal: item.isEnabled = !battery.helperMissing
            }
        }
        let sleep = menu.addItem(withTitle: battery.file.sleepBlocked ? "Разрешить сон" : "Запретить сон", action: #selector(toggleSleep), keyEquivalent: "")
        sleep.target = self
        sleep.isEnabled = !battery.helperMissing
        menu.addItem(.separator())
        menu.addItem(withTitle: "Перезапустить", action: #selector(restart), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Выйти", action: #selector(quit), keyEquivalent: "").target = self
        // Let the status bar place the menu: a manual popUp sometimes opens it too high, with a scroll arrow.
        statusItem?.menu = menu
        sender.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func openWindowFromMenu() { showWindow() }

    @objc private func restoreAutoFromMenu() { state.restoreAutomatic() }

    @objc private func selectProfile(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let id = UUID(uuidString: value) else { return }
        state.selectedPreset = id
        state.applyProfile()
    }

    @objc private func setLimit(_ sender: NSMenuItem) {
        LimitPrompt.change(battery, limit: sender.tag, enabled: true)
        if battery.file.mode != .normal { battery.setMode(.normal) }
    }
    @objc private func setChargeMode(_ sender: NSMenuItem) { (sender.representedObject as? String).flatMap(ChargeMode.init(rawValue:)).map(battery.setMode) }
    @objc private func toggleSleep() { battery.setSleepBlocked(!battery.file.sleepBlocked) }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func restart() { NSApp.relaunch() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(); return true
    }

    private func showWindow() {
        if window == nil {
            let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 930, height: 580), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.title = "Panda MacOS Control"
            panel.contentViewController = NSHostingController(rootView: DashboardView(state: state, battery: battery))
            panel.contentMinSize = NSSize(width: 900, height: 560)
            panel.center()
            panel.setFrameAutosaveName("PandaMainWindow")
            // Drop the whole SwiftUI tree when the window closes so a hidden window costs nothing.
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { [weak self, weak panel] _ in
                DispatchQueue.main.async {
                    panel?.contentViewController = nil // AppKit may keep the closed window alive; the SwiftUI tree must go regardless
                    self?.window = nil
                    self?.state.windowVisible = false
                }
            }
            window = panel
            state.windowVisible = true
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}

extension NSApplication {
    @MainActor func relaunch() {
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.1; done; exec /usr/bin/open \"$2\"", "panda-restart", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        do { try launcher.run(); terminate(nil) }
        catch { presentError(error) }
    }
}
