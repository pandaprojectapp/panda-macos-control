import SwiftUI
import Charts
import ServiceManagement

struct DashboardView: View {
    @ObservedObject var state: AppState
    @ObservedObject var battery: BatteryController
    @State private var showingAbout = false
    @ObservedObject private var loginItem = LoginItem.shared
    @State private var sensorOrder = [KeyPathComparator(\Sensor.name)]

    var body: some View {
        VStack(spacing: 0) {
            header
            if battery.helperMissing { HelperBanner(battery: battery).padding([.horizontal, .top], 14) }
            Group {
                if state.selectedPanel == .overview {
                    HStack(alignment: .top, spacing: 14) { profilesPanel; VStack(spacing: 14) { fansPanel; sensorsPanel } }.padding(14)
                } else if state.selectedPanel == .processes {
                    ProcessMonitorView()
                } else {
                    BatteryView(battery: battery)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
            footer
        }
        .background(PandaBackground())
        .frame(minWidth: 960, minHeight: 620)
        .sheet(isPresented: $showingAbout) {
            VStack(spacing: 10) {
                Text("🐼").font(.system(size: 64))
                Text("Panda MacOS Control").font(.title.bold())
                Text("Вентиляторы, аккумулятор и система — бесплатно и без подписок.").foregroundStyle(.secondary)
                Button("Закрыть") { showingAbout = false }.keyboardShortcut(.defaultAction)
            }
            .padding(40)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                Text("🐼").font(.system(size: 26))
                VStack(alignment: .leading, spacing: 0) {
                    Text("Panda").font(.title3.weight(.heavy)) + Text(" MacOS Control").font(.title3.weight(.light))
                    Text(Self.machine).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            PillTabs(items: DashboardPanel.allCases.map { ($0, $0.rawValue, $0.icon) },
                     selection: $state.selectedPanel)
            Spacer()
            HelperPill(battery: battery)
            if let sensor = selectedSensor {
                Label(String(format: "%.1f °C", sensor.temperature), systemImage: "thermometer.medium")
                    .monospacedDigit().font(.callout.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Palette.temperature(sensor.temperature).opacity(0.18)))
                    .foregroundStyle(Palette.temperature(sensor.temperature))
            }
            Button { state.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .help("Обновить показания")
            Button { NSApp.relaunch() } label: { Image(systemName: "power") }
                .help("Перезапустить программу")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(.bar)
    }

    private var sensorsPanel: some View {
        PandaCard(title: "Температурные датчики", icon: "thermometer.medium", tint: Palette.heat, stretch: true) {
            SensorTable(sensors: state.snapshot.sensors, order: $sensorOrder)
                .scrollContentBackground(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var fansPanel: some View {
        PandaCard(title: "Вентиляторы", icon: "fan.fill") {
            if state.snapshot.fans.isEmpty {
                Text("В этом Mac нет вентиляторов (пассивное охлаждение).")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(Array(state.snapshot.fans), id: \.id) { fan in fanRow(fan) }
            }
        }
    }

    private var profilesPanel: some View {
            PandaCard(title: "Профили охлаждения", icon: "slider.horizontal.3", tint: Palette.system, stretch: true) {
                profileEditor
                Divider().padding(.vertical, 4)
                VStack(alignment: .leading, spacing: 6) {
                        if !state.hasFans {
                            Text("У этого Mac нет вентиляторов — управление охлаждением недоступно.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        } else if state.automaticConfirmed && state.activeProfile == nil {
                            Button { state.applyProfile() } label: { Label("Применить профиль", systemImage: "play.fill") }
                                .buttonStyle(.borderedProminent).tint(.blue)
                                .disabled(state.applying || state.restoring || state.fanTargets == nil || battery.helperMissing)
                            if battery.helperMissing {
                                Text("Профили включаются через системного помощника — установите его (кнопка вверху окна).").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            Button { state.restoreAutomatic() } label: { Label("Вернуть управление macOS", systemImage: "arrow.uturn.backward") }
                                .buttonStyle(.borderedProminent).tint(.orange)
                                .disabled(state.applying || state.restoring)
                        }
                        if let message = state.recoveryMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
        .frame(width: 380)
        .frame(maxHeight: .infinity)
    }

    private func fanRow(_ fan: Fan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                SpinningFan(rpm: fan.rpm)
                VStack(alignment: .leading, spacing: 2) {
                    Text(fanName(fan.id)).font(.headline)
                    Text(fan.isAutomatic ? "Автоматически" : "Ручное управление")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill((fan.isAutomatic ? Color.green : Color.orange).opacity(0.18)))
                        .foregroundStyle(fan.isAutomatic ? Color.green : Color.orange)
                }
                Spacer()
                Text(fan.rpm.map { "\($0.formatted())" } ?? "—").monospacedDigit()
                    .font(.system(size: 28, weight: .bold, design: .rounded)).foregroundStyle(Palette.fans)
                    .help("Фактические обороты вентилятора")
                Text("RPM").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            RangeBar(value: Double(fan.rpm ?? 0), range: Double(fan.minimum ?? 0)...Double(max(fan.maximum ?? 1, (fan.minimum ?? 0) + 1)))
            HStack {
                Text("Мин. \(rpmLabel(fan.minimum))")
                Text("Задано \(rpmLabel(fan.target))")
                    .help("Целевые обороты, которые сообщает контроллер SMC")
                Text("Макс. \(rpmLabel(fan.maximum))")
                Spacer()
            }
            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            if fan.id != state.snapshot.fans.last?.id { Divider().padding(.vertical, 4) }
        }
    }

    private var profileEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Spacer()
                Button { state.addPreset() } label: { Image(systemName: "plus") }
                Button { state.deleteSelected() } label: { Image(systemName: "minus") }.disabled(state.selectedPreset == nil)
            }
            List(selection: $state.selectedPreset) {
                ForEach(state.presets) { Text($0.name).tag(Optional($0.id)) }
            }
            .frame(height: 90)
            .scrollContentBackground(.hidden)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.10)))
            if let binding = state.selectedBinding() {
                TextField("Название профиля", text: Binding(get: { binding.wrappedValue.name }, set: { var p = binding.wrappedValue; p.name = $0; state.update(p) }))
                Picker("Режим", selection: Binding(get: { binding.wrappedValue.mode }, set: { var p = binding.wrappedValue; p.mode = $0; state.update(p) })) {
                    ForEach(PresetMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Датчик", selection: Binding(get: { binding.wrappedValue.sensorID ?? state.selectedSensorID ?? "" }, set: { var p = binding.wrappedValue; p.sensorID = $0; state.update(p) })) {
                    ForEach(state.snapshot.sensors.sorted { ($0.name, $0.id) < ($1.name, $1.id) }) { Text($0.name).tag($0.id) }
                }
                // The temperature range drives both modes.
                HStack {
                        Text("От")
                        NumberField(placeholder: "°C", value: binding.wrappedValue.minimumTemperature) { var p = binding.wrappedValue; p.minimumTemperature = $0; return state.update(p) }
                            .frame(width: 70)
                        Text("°C до")
                        NumberField(placeholder: "°C", value: binding.wrappedValue.maximumTemperature) { var p = binding.wrappedValue; p.maximumTemperature = $0; return state.update(p) }
                            .frame(width: 70)
                        Text("°C")
                    }
                if binding.wrappedValue.mode == .manualCurve {
                    HStack {
                        Text("RPM от")
                        NumberField(placeholder: "RPM", value: Double(binding.wrappedValue.minimumRPM)) { var p = binding.wrappedValue; p.minimumRPM = Int($0.rounded()); return state.update(p) }
                            .frame(width: 80)
                        Text("до")
                        NumberField(placeholder: "RPM", value: Double(binding.wrappedValue.maximumRPM)) { var p = binding.wrappedValue; p.maximumRPM = Int($0.rounded()); return state.update(p) }
                            .frame(width: 80)
                    }
                }
                if let hint = state.profileHint {
                    Label(hint, systemImage: "exclamationmark.circle.fill").font(.caption).foregroundStyle(.red)
                }
                CurvePreview(state: state, preset: binding.wrappedValue)
            }
        }
    }

    private var footer: some View {
        HStack {
            if let error = state.error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).lineLimit(2) }
            Spacer()
            Toggle("Автозапуск", isOn: Binding(get: { loginItem.enabled }, set: { loginItem.set($0) })).toggleStyle(.checkbox)
            Button("О программе") { showingAbout = true }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(.bar)
    }

    private var selectedSensor: Sensor? {
        let id = state.selectedPreset.flatMap { selected in state.presets.first { $0.id == selected }?.sensorID } ?? state.selectedSensorID
        return state.snapshot.sensors.first { $0.id == id } ?? state.snapshot.sensors.first
    }

    /// "MacBook Pro 14″ · Apple M5": product name from IORegistry / hw.model, diagonal and CPU brand.
    private static let machine: String = {
        func sysctlText(_ name: String) -> String {
            var size = 0
            sysctlbyname(name, nil, &size, nil, 0)
            var raw = [CChar](repeating: 0, count: max(size, 1))
            return sysctlbyname(name, &raw, &size, nil, 0) == 0 ? String(cString: raw) : ""
        }
        let model = sysctlText("hw.model")
        func readProductName(entry: io_registry_entry_t) -> String? {
            guard entry != 0 else { return nil }
            defer { IOObjectRelease(entry) }
            guard let data = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data else { return nil }
            let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .controlCharacters.union(.whitespacesAndNewlines))
            let base = raw.components(separatedBy: " (").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return base.isEmpty ? nil : base
        }
        let platformName = readProductName(entry: IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product"))
            ?? readProductName(entry: IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice")))
        let kind = platformName
            ?? [("MacBookPro", "MacBook Pro"), ("MacBookAir", "MacBook Air"), ("MacBook", "MacBook"), ("Macmini", "Mac mini"), ("iMacPro", "iMac Pro"), ("iMac", "iMac"), ("MacPro", "Mac Pro")]
            .first { model.hasPrefix($0.0) }?.1 ?? "Mac"
        let builtIn = NSScreen.screens.compactMap { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID }.first { CGDisplayIsBuiltin($0) != 0 }
        let inches = builtIn.map { id -> String in
            let mm = CGDisplayScreenSize(id)
            return mm.width > 0 ? "\(Int((hypot(mm.width, mm.height) / 25.4).rounded()))″" : ""
        } ?? ""
        var arm = 0, armSize = MemoryLayout<Int>.size
        let isArm = sysctlbyname("hw.optional.arm64", &arm, &armSize, nil, 0) == 0 && arm == 1
        let brand = sysctlText("machdep.cpu.brand_string")
        let arch = isArm ? (brand.hasPrefix("Apple") ? brand : "Apple Silicon") : "Intel"
        return [[kind, inches].filter { !$0.isEmpty }.joined(separator: " "), arch].joined(separator: " · ")
    }()

    private func rpmLabel(_ value: Int?) -> String { value.map { $0.formatted() } ?? "—" }

    private func fanName(_ id: Int) -> String {
        if state.snapshot.fans.count == 1 { return "Вентилятор" }
        return id == 0 ? "Левый вентилятор" : id == 1 ? "Правый вентилятор" : "Вентилятор \(id + 1)"
    }
}

/// What the profile does with the fan: below "От" macOS drives it (grey zone), from "От" the profile ramps
/// from macOS's speed at that moment (here: the minimum, the usual case) up to its ceiling at "До".
private struct CurvePreview: View {
    @ObservedObject var state: AppState
    let preset: Preset

    private struct Point: Identifiable { let id: Int; let temperature: Double; let rpm: Int }

    private var points: [Point] {
        let from = preset.minimumTemperature
        let fanID = state.snapshot.fans.first?.id ?? 0
        return stride(from: from, through: 100, by: 1).enumerated().compactMap { i, t in
            FanTargets.rpm(for: preset, temperature: t, fans: state.snapshot.fans)?[fanID].map { Point(id: i, temperature: t, rpm: $0) }
        }
    }

    var body: some View {
        let from = preset.minimumTemperature
        let band = max(0, preset.hysteresis)
        let top = Double(state.snapshot.fans.first?.maximum ?? 6000)
        VStack(alignment: .leading, spacing: 4) {
            Chart {
                RectangleMark(xStart: .value("°C", 30), xEnd: .value("°C", max(30, from - band)), yStart: .value("RPM", 0), yEnd: .value("RPM", top))
                    .foregroundStyle(Color.gray.opacity(0.18))
                    .annotation(position: .overlay) { Text("macOS").font(.caption2.bold()).foregroundStyle(.secondary) }
                RectangleMark(xStart: .value("°C", max(30, from - band)), xEnd: .value("°C", from), yStart: .value("RPM", 0), yEnd: .value("RPM", top))
                    .foregroundStyle(Color.gray.opacity(0.08))
                ForEach(points) { p in
                    LineMark(x: .value("°C", p.temperature), y: .value("RPM", p.rpm)).foregroundStyle(Color.purple).lineStyle(StrokeStyle(lineWidth: 2.5))
                }
            }
            .chartXScale(domain: 30...100)
            .chartYScale(domain: 0...top)
            .frame(height: 110)
            Text("Ниже \(Int(from)) °C вентиляторами управляет сама macOS. С \(Int(from)) °C профиль \(preset.mode == .manualCurve ? "поднимает обороты с \(preset.minimumRPM) до \(preset.maximumRPM) RPM к \(Int(preset.maximumTemperature)) °C" : "подхватывает их с текущих оборотов и плавно доводит до максимума к \(Int(preset.maximumTemperature)) °C"). Обратно macOS получает их ниже \(Int(from - band)) °C — так вентиляторы не переключаются туда-сюда.")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
