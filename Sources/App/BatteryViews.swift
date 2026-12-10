import SwiftUI
import Charts
import ServiceManagement

enum BatterySection: String, CaseIterable, Identifiable {
    case dashboard = "Сводка", charging = "Лимит заряда", sleep = "Сон и крышка"
    case power = "Энергосбережение", schedule = "По расписанию", commands = "Команды и ярлыки", appearance = "Вид и запуск"
    var id: Self { self }
    var subtitle: String {
        switch self {
        case .dashboard: "Заряд, здоровье, графики"
        case .charging: "До скольких % заряжать"
        case .sleep: "Не засыпать с закрытой крышкой"
        case .power: "Экономия и прожорливые приложения"
        case .schedule: "Лимит по часам и действия"
        case .commands: "Управление из «Команд» и Терминала"
        case .appearance: "Строка меню, Dock, тема"
        }
    }
    var icon: String {
        switch self {
        case .dashboard: "square.grid.2x2"; case .charging: "battery.75"; case .sleep: "moon"
        case .power: "bolt"; case .schedule: "calendar"; case .commands: "command"; case .appearance: "paintbrush"
        }
    }
}

struct BatteryView: View {
    @ObservedObject var battery: BatteryController
    @State private var section: BatterySection = .dashboard

    var body: some View {
        HStack(spacing: 0) {
            List(BatterySection.allCases.filter { $0 != .schedule || battery.file.charge.enabled }, selection: $section) { item in
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.rawValue).font(.callout.weight(.semibold))
                        Text(item.subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                } icon: { Image(systemName: item.icon) }
                .padding(.vertical, 3).tag(item)
            }
                .listStyle(.sidebar).scrollContentBackground(.hidden).frame(width: 250)
                .onChange(of: battery.file.charge.enabled) { if !$0 && section == .schedule { section = .charging } }
                .background(.thinMaterial)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let message = battery.message {
                        Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.12)))
                    }
                    switch section {
                    case .dashboard: BatteryDashboard(battery: battery)
                    case .charging: ChargingSettingsView(battery: battery).disabled(battery.helperMissing)
                    case .sleep: SleepSettingsView(battery: battery)
                    case .power: PowerSettingsView(battery: battery)
                    case .schedule: ScheduleView(battery: battery).disabled(battery.helperMissing)
                    case .commands: CommandsView()
                    case .appearance: AppearanceView(battery: battery)
                    }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .animation(.easeInOut(duration: 0.2), value: section)
            }
            .id(section) // the scroll position lives in the ScrollView: a new one per section starts at the top
        }
    }
}

private struct Card<Content: View>: View {
    let title: String; let icon: String; var tint: LinearGradient = Palette.battery; @ViewBuilder var content: Content
    var body: some View { PandaCard(title: title, icon: icon, tint: tint, stretch: true) { content } }
}

private struct Row: View {
    let name: String; let value: String
    var body: some View { HStack { Text(name).foregroundStyle(.secondary); Spacer(); Text(value).monospacedDigit() }.font(.callout) }
}

private func minutes(_ m: Int?) -> String { m.map { $0 < 0 ? "считается…" : "\($0 / 60) ч \($0 % 60) мин" } ?? "—" }

struct BatteryDashboard: View {
    @ObservedObject var battery: BatteryController
    var body: some View {
        let b = battery.battery
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Card(title: "Уровень заряда", icon: "battery.100") {
                    HStack {
                        Spacer()
                        BatteryRing(level: b?.level,
                                    limit: battery.chargeControlSupported ? battery.currentLimit : nil,
                                    charging: b?.charging == true,
                                    limitSubtitle: (battery.helperReady && !battery.chargeControlSupported) ? "лимит в macOS" : nil)
                        Spacer()
                    }
                    Text(battery.stateTitle).font(.callout.weight(.semibold)).frame(maxWidth: .infinity)
                    Row(name: "Контроль заряда", value: chargeBackendSummary)
                    Row(name: "Заряд по данным контроллера", value: b?.rawLevel.map { "\($0)%" } ?? "—")
                    Row(name: "До полной зарядки", value: b?.charging == true ? minutes(b?.minutesToFull) : "—")
                    Row(name: "Осталось работы", value: b?.pluggedIn == false ? minutes(b?.minutesToEmpty) : "—")
                }
                Card(title: "Здоровье батареи", icon: "heart.fill", tint: Palette.heat) {
                    Row(name: "Проектная ёмкость", value: b?.designCapacity.map { "\($0) мА·ч" } ?? "—")
                    Row(name: "Максимальная ёмкость", value: b?.fullCapacity.map { "\($0) мА·ч" } ?? "—")
                    Row(name: "Здоровье", value: b?.healthPercent.map { "\($0)%" } ?? "—")
                    Row(name: "Состояние по данным macOS", value: b?.condition ?? "—")
                    Row(name: "Циклы перезарядки", value: b?.cycles.map(String.init) ?? "—")
                }
                Card(title: "Сетевой адаптер", icon: "powerplug.fill", tint: Palette.fans) {
                    Row(name: "Подключён", value: battery.helperInflowActive
                        ? "отключён программно (\(battery.capabilities?.adapter.rawValue.uppercased() ?? "SMC"))"
                        : (b.map { $0.physicallyConnected ? "да" : "нет" } ?? "—"))
                    Row(name: "Мощность", value: b?.adapterWatts.map { "\($0) Вт" } ?? "—")
                    Row(name: "Напряжение", value: b?.adapterVoltage.map { String(format: "%.1f В", $0) } ?? "—")
                    Row(name: "Ток", value: b?.adapterCurrent.map { String(format: "%.2f А", $0) } ?? "—")
                    if let problem = b?.adapterProblem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }.fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                Card(title: "Температура аккумулятора", icon: "thermometer.medium", tint: Palette.heat) {
                    Text(b?.temperature.map { String(format: "%.1f °C", $0) } ?? "—").font(.system(.title, design: .rounded).bold()).monospacedDigit()
                        .foregroundStyle(Palette.temperature(b?.temperature ?? 0))
                    Chart(battery.samples.filter { $0.temperature != nil }) {
                        LineMark(x: .value("Время", $0.date), y: .value("°C", $0.temperature ?? 0)).interpolationMethod(.catmullRom).foregroundStyle(Palette.heat)
                    }
                    .frame(height: 110)
                    .overlay { if battery.samples.count < 2 { Text("График появится через минуту").font(.caption).foregroundStyle(.secondary) } }
                }
                Card(title: "Энергопотребление", icon: "bolt.fill", tint: Palette.system) {
                    Text(b?.batteryWatts.map { String(format: "%+.1f Вт", $0) } ?? "—").font(.system(.title, design: .rounded).bold()).monospacedDigit()
                    Text("«+» — заряжается, «−» — расходуется").font(.caption).foregroundStyle(.secondary)
                    Chart(battery.samples.filter { $0.watts != nil }) {
                        LineMark(x: .value("Время", $0.date), y: .value("Вт", $0.watts ?? 0)).interpolationMethod(.catmullRom).foregroundStyle(Palette.system)
                    }
                    .frame(height: 92)
                    .overlay { if battery.samples.count < 2 { Text("График появится через минуту").font(.caption).foregroundStyle(.secondary) } }
                }
            }.fixedSize(horizontal: false, vertical: true)
            Card(title: "Уровень заряда за сеанс", icon: "chart.xyaxis.line") {
                Chart(battery.samples) {
                    AreaMark(x: .value("Время", $0.date), y: .value("%", $0.level)).interpolationMethod(.catmullRom)
                        .foregroundStyle(LinearGradient(colors: [.mint.opacity(0.6), .mint.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Время", $0.date), y: .value("%", $0.level)).interpolationMethod(.catmullRom).foregroundStyle(Palette.battery)
                    if battery.chargeControlSupported {
                        RuleMark(y: .value("Лимит", battery.currentLimit ?? 100)).foregroundStyle(.orange).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                }
                .chartYScale(domain: 0...100).frame(height: 120)
                .overlay { if battery.samples.count < 2 { Text("График появится через минуту").font(.caption).foregroundStyle(.secondary) } }
            }
            HStack(spacing: 12) {
                Card(title: "Калибровка", icon: "slider.horizontal.3", tint: Palette.fans) {
                    Text("Последняя: " + (battery.file.charge.lastCalibration?.formatted(date: .abbreviated, time: .shortened) ?? "—")).font(.callout)
                    if battery.file.calibration == nil { Button("Начать калибровку") { battery.startCalibration() } }
                    else { Button("Остановить калибровку") { battery.stopCalibration() } }
                }
                Card(title: "Сон", icon: "moon.fill", tint: Palette.system) {
                    Text(battery.file.sleepBlocked ? "Сон запрещён" : "Сон работает как в macOS").font(.callout)
                    Button(battery.file.sleepBlocked ? "Разрешить" : "Запретить") { battery.setSleepBlocked(!battery.file.sleepBlocked) }
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
    private var chargeBackendSummary: String {
        switch battery.capabilities?.charge {
        case .bclm: return battery.smcLimit.map { "BCLM: \($0)%" } ?? "—"
        case .chte: return battery.decision?.paused == true ? "CHTE: пауза" : "CHTE: разрешено"
        case .ch0b: return battery.decision?.paused == true ? "CH0B: пауза" : "CH0B: разрешено"
        case .unsupported: return "Через настройки macOS"
        case nil: return battery.smcLimit.map { "\($0)%" } ?? "—"
        }
    }
}

struct ChargingSettingsView: View {
    @ObservedObject var battery: BatteryController
    /// A slider value being dragged during a schedule period; the question comes when the drag ends.
    @State private var draft: Int?
    /// The limit in force now: the schedule's while a period runs, otherwise the main one.
    private var shown: Int { battery.activePeriod?.limit ?? battery.file.charge.limit }

    /// Applies a change at once, or asks first when a schedule period is in force.
    private func request(limit: Int? = nil, enabled: Bool? = nil) {
        LimitPrompt.change(battery, limit: limit, enabled: enabled)
        draft = nil
    }

    var body: some View {
        let chargeUnsupported = battery.helperReady && !battery.chargeControlSupported
        VStack(alignment: .leading, spacing: 14) {
          Card(title: "Лимит заряда", icon: "battery.75") {
            Toggle("Управлять зарядкой", isOn: Binding(get: { battery.file.charge.enabled }, set: { battery.changeMain(enabled: $0, how: .mainOnly) }))
                .toggleStyle(.switch)
            if chargeUnsupported {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("На этой модели Mac и версии macOS Apple убрала SMC-ключи ограничения заряда (BCLM, CHTE, CH0B) и перенесла жёсткий лимит в «Системные настройки → Аккумулятор». Разрядка от сети через SMC (\(battery.adapterControlSupported ? (battery.capabilities?.adapter.rawValue.uppercased() ?? "SMC") : "при наличии")), калибровка, запрет сна, энергосбережение и вентиляторы продолжают работать.")
                            .font(.caption).fixedSize(horizontal: false, vertical: true)
                        Link("Открыть «Системные настройки → Аккумулятор»", destination: URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")!)
                            .font(.caption)
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.10)))
            }
            if let p = battery.activePeriod {
                Label("Лимит задан расписанием «\(p.name)»" + (p.occurrenceEnd(after: Date()).map { " до " + $0.formatted(date: .omitted, time: .shortened) } ?? "") + ". Основной лимит — \(battery.file.charge.limit)%: он действует в часы без расписания.", systemImage: "calendar.badge.clock")
                    .font(.callout).foregroundStyle(.indigo).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("\(draft ?? shown)%").font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(Palette.battery).frame(width: 96, alignment: .leading)
                Slider(value: Binding(get: { Double(draft ?? shown) }, set: { value in
                    if battery.activePeriod == nil { battery.file.charge.limit = Int(value) } else { draft = Int(value) }
                }), in: 20...100, step: 1) { editing in
                    if !editing, let draft { request(limit: draft) }
                }
                .tint(.mint)
                Stepper("", onIncrement: { request(limit: min(100, shown + 1)) },
                        onDecrement: { request(limit: max(20, shown - 1)) }).labelsHidden().help("Точнее на 1%")
            }
            Text(chargeUnsupported
                 ? "Задаёт целевой уровень для кнопки «Разрядить до лимита» и калибровки. Верхний лимит зарядки на этом Mac настраивается в «Системных настройках → Аккумулятор»."
                 : battery.capabilities?.charge == .bclm
                 ? "Лимит хранится в контроллере SMC, поэтому действует, даже когда Mac спит, выключен или Panda закрыта."
                 : "На Apple Silicon лимит и паузу зарядки поддерживает системный помощник, пока Mac включён и приложение запущено.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !chargeUnsupported {
                HStack(spacing: 4) {
                    Text("Совет: выключите «Оптимизированную зарядку», иначе macOS будет вмешиваться в лимит.").font(.caption).foregroundStyle(.secondary)
                    Link("Открыть настройки аккумулятора", destination: URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")!).font(.caption)
                }
            }
            HStack {
                Button("Полная зарядка") { battery.setMode(.fullCharge) }.disabled(battery.file.mode == .fullCharge || chargeUnsupported)
                Button("Приостановить зарядку") { battery.setMode(.pause) }.disabled(battery.file.mode == .pause || chargeUnsupported)
                Button("Разрядить до лимита") { battery.setMode(.discharge) }.disabled(battery.file.mode == .discharge || (chargeUnsupported && !battery.adapterControlSupported))
                Button("Обычный режим") { battery.setMode(.normal) }.disabled(battery.file.mode == .normal)
            }
            .buttonStyle(.bordered)
            .disabled(battery.currentLimit == nil)
            if battery.currentLimit == nil {
                Text("Включите «Управлять зарядкой», чтобы использовать лимит, режимы и планировщик «По расписанию». Сейчас Mac заряжается до 100%, как обычно.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
          }
          Card(title: "Бережная зарядка", icon: "sparkles", tint: Palette.fans) {
            Toggle("Автоматическая разрядка до лимита при подключённом адаптере", isOn: $battery.file.charge.autoDischarge)
                .disabled(chargeUnsupported)
            Text(chargeUnsupported
                 ? "Авторазрядка, парусный режим и защита от перегрева требуют аппаратной паузы зарядки в SMC и отключены на этом Mac, чтобы не вызывать лишние циклы."
                 : battery.capabilities?.adapter == .chie || battery.capabilities?.adapter == .ch0i
                 ? "Помощник отключает приток от адаптера через SMC (\(battery.capabilities?.adapter.rawValue.uppercased() ?? "SMC")). Если приложение закроется или заряд упадёт до 15%, питание от сети вернётся автоматически."
                 : "Mac работает от аккумулятора, не отключая адаптер. Если Panda закроется, macOS сама вернёт питание от сети.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Stepper("Парусный режим: \(battery.file.charge.sailing)% — не подзаряжать, пока заряд не опустится на столько ниже лимита", value: $battery.file.charge.sailing, in: 0...15)
                .disabled(chargeUnsupported)
            Toggle("Защита от перегрева", isOn: $battery.file.charge.heatProtection)
                .disabled(chargeUnsupported)
            Stepper("Останавливать зарядку выше \(Int(battery.file.charge.maxTemperature)) °C", value: $battery.file.charge.maxTemperature, in: 25...50, step: 1)
                .disabled(chargeUnsupported || !battery.file.charge.heatProtection)
          }
          Card(title: "Калибровка", icon: "arrow.triangle.2.circlepath", tint: Palette.system) {
            HStack(spacing: 8) {
                ForEach(CalibrationStep.allCases, id: \.self) { step in
                    Text(step.title).font(.caption).padding(6)
                        .background(Capsule().fill(step == battery.file.calibration ? AnyShapeStyle(Palette.battery) : AnyShapeStyle(Color.primary.opacity(0.07))))
                        .foregroundStyle(step == battery.file.calibration ? Color.white : Color.primary)
                }
            }
            Picker("Автоматическая калибровка", selection: $battery.file.charge.calibrationWeeks) {
                Text("Выключена").tag(0); Text("Каждую неделю").tag(1); Text("Каждые 2 недели").tag(2); Text("Каждый месяц").tag(4); Text("Каждые 2 месяца").tag(8)
            }.frame(maxWidth: 360)
            if battery.file.calibration == nil { Button("Начать калибровку сейчас") { battery.startCalibration() } }
            else { Button("Остановить калибровку") { battery.stopCalibration() } }
          }
        }
    }
}

struct SleepSettingsView: View {
    @ObservedObject var battery: BatteryController
    var body: some View {
        Card(title: "Сон и крышка", icon: "moon.stars.fill", tint: Palette.system) {
            Text("Если включён запрет сна, системный помощник удерживает Mac от засыпания с автоматическим возвратом (при закрытии приложения сон включается снова). На Intel Mac лимит заряда действует в SMC даже во сне.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Запретить сон (в том числе при закрытой крышке)", isOn: Binding(get: { battery.file.sleepBlocked }, set: { battery.setSleepBlocked($0) }))
                .disabled(battery.helperMissing)
            HStack {
                Text("Снова включить сон при заряде")
                Slider(value: Binding(get: { Double(battery.file.sleepResumeLevel) }, set: { battery.file.sleepResumeLevel = Int($0) }), in: 5...95, step: 1)
                Text("\(battery.file.sleepResumeLevel)%").monospacedDigit().frame(width: 44)
            }
            Toggle("Снова включить сон при отключении адаптера", isOn: $battery.file.sleepResumeOnUnplug)
            Divider()
            Toggle("Блокировать экран при закрытии крышки, если сон запрещён", isOn: $battery.file.lockOnLidClose)
            Toggle("Разрешить выключение дисплея и заставку, пока сон запрещён", isOn: $battery.file.allowDisplaySleep)
            Toggle("Выключать звук, когда дисплей выключен, а сон запрещён", isOn: $battery.file.muteWhenDisplayOff)
        }
    }
}

struct PowerSettingsView: View {
    @ObservedObject var battery: BatteryController
    @State private var processes: [ProcessRow] = []
    var body: some View {
        Card(title: "Энергосбережение", icon: "bolt.fill", tint: Palette.heat) {
            Picker("Режим энергосбережения", selection: Binding(get: { battery.lowPowerMode ?? .never }, set: { battery.setLowPower($0) })) {
                ForEach(LowPowerMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }.frame(maxWidth: 380).disabled(battery.helperMissing)
            Divider()
            Text("Приложения с высоким потреблением энергии").font(.headline)
            Picker("Порог", selection: $battery.file.highEnergyThreshold) {
                Text("Низкий (10% CPU)").tag(10.0); Text("Средний (25% CPU)").tag(25.0); Text("Высокий (50% CPU)").tag(50.0)
            }.frame(maxWidth: 380)
            Toggle("Учитывать фоновые процессы", isOn: $battery.file.includeBackground)
            if processes.isEmpty { Text("Сейчас ничего не превышает порог.").foregroundStyle(.secondary) }
            ForEach(processes) { p in
                HStack { Text(p.name); Spacer(); Text(String(format: "%.1f%% CPU", p.cpu)).monospacedDigit(); Text(p.memory).monospacedDigit().frame(width: 70, alignment: .trailing) }
            }
        }
        .task(id: "\(battery.file.highEnergyThreshold)-\(battery.file.includeBackground)") {
            while !Task.isCancelled {
                let sample = await Task.detached(priority: .utility) { SystemMonitor.read() }.value
                let apps = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map { Int($0.processIdentifier) })
                processes = (sample?.processes ?? []).filter { $0.cpu >= battery.file.highEnergyThreshold && (battery.file.includeBackground || apps.contains($0.id)) }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }
}

struct ScheduleView: View {
    @ObservedObject var battery: BatteryController
    static let weekdayNames = ["Вс", "Пн", "Вт", "Ср", "Чт", "Пт", "Сб"]
    static let colors: [Color] = [.indigo, .orange, .pink, .teal, .purple, .blue]
    private let periodTemplates: [(String, LimitPeriod)] = [
        ("Ночь 23:00–9:00 → 55%", LimitPeriod(name: "Ночь", limit: 55, start: 23 * 60, end: 9 * 60)),
        ("Работа в будни 9:00–18:00 → 80%", LimitPeriod(name: "Работа", limit: 80, start: 9 * 60, end: 18 * 60, weekdays: [2, 3, 4, 5, 6])),
        ("Выходные целиком → 100%", LimitPeriod(name: "Выходные", limit: 100, start: 0, end: 0, weekdays: [1, 7])),
    ]
    private let taskTemplates: [(String, ScheduledTask)] = [
        ("Полная зарядка утром в будни", ScheduledTask(hour: 7, minute: 0, weekdays: [2, 3, 4, 5, 6], action: .fullCharge)),
        ("Обычный режим вечером", ScheduledTask(hour: 21, minute: 0, action: .resume)),
        ("Калибровка по воскресеньям", ScheduledTask(hour: 10, minute: 0, weekdays: [1], action: .calibrate)),
    ]
    /// `.setLimit(-1)` stands for "change the main limit"; its value is edited next to the picker.
    private let actions: [TaskAction] = [.fullCharge, .pause, .resume, .discharge, .calibrate, .setLimit(-1), .blockSleep, .allowSleep, .lowPower(.always), .lowPower(.never)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Card(title: "Сейчас", icon: "clock.fill", tint: Palette.battery) { status }
            Card(title: "Неделя", icon: "calendar", tint: Palette.heat) {
                WeekCalendar(periods: battery.file.periods, skip: battery.file.periodSkip, tasks: battery.file.tasks, baseLimit: battery.file.charge.enabled ? battery.file.charge.limit : nil, color: color(of:))
            }
            Card(title: "Лимит по времени", icon: "calendar.badge.clock", tint: Palette.fans) { periods }
            Card(title: "Разовые действия", icon: "bolt.badge.clock", tint: Palette.system) { tasks }
            Card(title: "История", icon: "list.bullet", tint: Palette.battery) { history }
        }
    }

    private func color(of period: LimitPeriod) -> Color {
        let i = battery.file.periods.firstIndex { $0.id == period.id } ?? 0
        return Self.colors[i % Self.colors.count]
    }

    private static func when(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened)
            : Calendar.current.isDateInTomorrow(date) ? "завтра в " + date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.wide).hour().minute())
    }

    @ViewBuilder private var status: some View {
        let main = battery.file.charge.enabled ? "основной лимит \(battery.file.charge.limit)%" : "без лимита (заряд до 100%)"
        if let p = battery.activePeriod {
            Text("Действует «\(p.name)»: лимит \(p.limit)%").font(.title3.bold()).foregroundStyle(color(of: p))
        } else {
            Text("Действует \(main)").font(.title3.bold())
        }
        if let id = battery.file.heldPeriod, let p = battery.file.periods.first(where: { $0.id == id }) {
            Label("Заряд после «\(p.name)» сохраняется: пока подключён адаптер, Panda не разряжает аккумулятор до нового лимита, но и не дозаряжает выше него. Удержание закончится, когда вы отключите адаптер, Mac уйдёт в сон или заряд сам опустится до лимита.", systemImage: "powerplug")
                .foregroundStyle(.teal).fixedSize(horizontal: false, vertical: true)
        }
        if let skip = battery.file.periodSkip, let p = battery.file.periods.first(where: { $0.id == skip.id }) {
            HStack {
                Label("«\(p.name)» пропущен до \(skip.until.formatted(date: .omitted, time: .shortened)) — сейчас действует основной лимит", systemImage: "forward.end")
                    .foregroundStyle(.orange)
                Button("Вернуть «\(p.name)»") { battery.resumeSkippedPeriod() }.controlSize(.small)
            }
        }
        if let next = LimitPeriod.nextChange(battery.file.periods, after: max(Date(), battery.file.periodSkip?.until ?? .distantPast)) {
            Text(next.period.map { "\(Self.when(next.date).capitalizedFirst) включится «\($0.name)» — лимит \($0.limit)%" }
                 ?? "\(Self.when(next.date).capitalizedFirst) вернётся \(main)").foregroundStyle(.secondary)
        } else if battery.file.periods.isEmpty {
            Text("Добавьте период ниже — например, держать 55% ночью, а днём заряжать как обычно.").foregroundStyle(.secondary)
        }
        if battery.file.mode != .normal || battery.file.calibration != nil {
            Label("Сейчас включён ручной режим «\(battery.stateTitle)» — он важнее расписания. Расписание продолжит работу после «Обычного режима».", systemImage: "info.circle")
                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var periods: some View {
        Text("В указанные часы Panda держит свой лимит, а в остальное время — основной из раздела «Лимит заряда». Если периоды пересекаются, действует тот, что выше в списке.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        let overlaps = LimitPeriod.overlaps(battery.file.periods)
        ForEach($battery.file.periods) { $period in
            PeriodRow(period: $period, color: color(of: period), overlaps: overlaps[period.id] ?? [], isFirst: battery.file.periods.first?.id == period.id,
                      moveUp: { if let i = battery.file.periods.firstIndex(where: { $0.id == period.id }), i > 0 { battery.file.periods.swapAt(i, i - 1) } },
                      delete: { battery.file.periods.removeAll { $0.id == period.id } })
        }
        HStack {
            Button { battery.file.periods.append(LimitPeriod(name: "Период \(battery.file.periods.count + 1)", limit: battery.file.charge.limit)) } label: { Label("Добавить период", systemImage: "plus") }
            Menu("Шаблоны") { ForEach(periodTemplates, id: \.0) { t in Button(t.0) { var p = t.1; p.id = UUID(); battery.file.periods.append(p) } } }.fixedSize()
        }
    }

    @ViewBuilder private var tasks: some View {
        Text("Один раз в заданное время: включить режим, поменять основной лимит, запретить сон и т.п.").font(.caption).foregroundStyle(.secondary)
        ForEach($battery.file.tasks) { $task in
            HStack(spacing: 8) {
                Toggle("", isOn: $task.enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                DatePicker("", selection: TimeBinding.date(Binding(get: { task.hour * 60 + task.minute }, set: { task.hour = $0 / 60; task.minute = $0 % 60 })), displayedComponents: .hourAndMinute).labelsHidden().fixedSize()
                Picker("", selection: Binding(get: { if case .setLimit = task.action { return TaskAction.setLimit(-1) }; return task.action },
                                              set: { task.action = $0 == .setLimit(-1) ? .setLimit(battery.file.charge.limit) : $0 })) {
                    ForEach(actions, id: \.self) { Text($0 == .setLimit(-1) ? "Основной лимит" : $0.title).tag($0) }
                }.labelsHidden().frame(width: 200)
                if case .setLimit(let n) = task.action {
                    LimitField(limit: Binding(get: { n }, set: { task.action = .setLimit($0) }))
                }
                WeekdayPicker(days: $task.weekdays)
                Spacer(minLength: 0)
                Button { battery.file.tasks.removeAll { $0.id == task.id } } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Удалить")
            }
        }
        HStack {
            Button { battery.file.tasks.append(ScheduledTask()) } label: { Label("Добавить действие", systemImage: "plus") }
            Menu("Шаблоны") { ForEach(taskTemplates, id: \.0) { t in Button(t.0) { var task = t.1; task.id = UUID(); battery.file.tasks.append(task) } } }.fixedSize()
        }
        Toggle("Выполнять пропущенные действия, если Mac спал или был выключен", isOn: $battery.file.runMissedTasks)
    }

    @ViewBuilder private var history: some View {
        if battery.file.history.isEmpty { Text("Здесь появятся выполненные действия и смена периодов.").foregroundStyle(.secondary) }
        ForEach(battery.file.history.prefix(30)) { run in
            HStack { Text(run.date.formatted(date: .abbreviated, time: .shortened)).monospacedDigit().foregroundStyle(.secondary); Text(run.title); Spacer(); Text(run.result).foregroundStyle(.secondary) }.font(.callout)
        }
    }
}

private extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }

enum TimeBinding {
    /// Minutes after midnight as a Date for an hour-and-minute picker.
    static func date(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
                set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0) })
    }
}

/// Any limit 20–100: type it or nudge it by one.
struct LimitField: View {
    @Binding var limit: Int
    var body: some View {
        HStack(spacing: 2) {
            NumberField(placeholder: "%", value: Double(limit)) { v in
                guard v.rounded() == v, (20...100).contains(Int(v)) else { return false }
                limit = Int(v); return true
            }
            .frame(width: 42).multilineTextAlignment(.trailing)
            Text("%")
            Stepper("", value: $limit, in: 20...100).labelsHidden()
        }
        .help("Лимит заряда от 20 до 100%")
    }
}

struct WeekdayPicker: View {
    @Binding var days: Set<Int>
    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...7, id: \.self) { i in
                let d = i % 7 + 1 // неделя с понедельника
                Toggle(ScheduleView.weekdayNames[d - 1], isOn: Binding(get: { days.contains(d) }, set: { if $0 { days.insert(d) } else { days.remove(d) } }))
                    .toggleStyle(.button).controlSize(.small)
            }
        }
    }
}

private struct PeriodRow: View {
    @Binding var period: LimitPeriod
    let color: Color
    let overlaps: [String]
    let isFirst: Bool
    let moveUp: () -> Void
    let delete: () -> Void

    private var hint: String {
        if period.weekdays.isEmpty { return "не выбран ни один день — период не действует" }
        if period.start == period.end { return "весь день" }
        let len = (period.end - period.start + 1440) % 1440
        return (period.start > period.end ? "через полночь, " : "") + "\(len / 60) ч" + (len % 60 > 0 ? " \(len % 60) мин" : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle("", isOn: $period.enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                Circle().fill(color).frame(width: 10, height: 10)
                TextField("Название", text: $period.name).frame(width: 140)
                Spacer()
                Text("Лимит").foregroundStyle(.secondary)
                LimitField(limit: $period.limit)
                Button(action: moveUp) { Image(systemName: "arrow.up") }.buttonStyle(.borderless).disabled(isFirst).help("Поднять выше — важнее при пересечении")
                Button(action: delete) { Image(systemName: "trash") }.buttonStyle(.borderless).help("Удалить период")
            }
            HStack(spacing: 8) {
                Text("с").foregroundStyle(.secondary)
                DatePicker("", selection: TimeBinding.date($period.start), displayedComponents: .hourAndMinute).labelsHidden().fixedSize()
                Text("до").foregroundStyle(.secondary)
                DatePicker("", selection: TimeBinding.date($period.end), displayedComponents: .hourAndMinute).labelsHidden().fixedSize()
                WeekdayPicker(days: $period.weekdays)
                Text(hint).font(.caption).foregroundStyle(period.weekdays.isEmpty ? .orange : .secondary).lineLimit(1)
            }
            Toggle("Держать до отключения адаптера", isOn: $period.keepUntilUnplugged)
                .toggleStyle(.checkbox).font(.caption)
                .help("Если период закончится, а Mac ещё на зарядке и следующий лимит ниже, Panda не будет разряжать аккумулятор до нового лимита — набранный заряд сохранится, пока вы не отключите адаптер. Выше нового лимита Mac при этом не дозаряжается.")
            if !overlaps.isEmpty {
                Label("Пересекается с " + overlaps.map { "«\($0)»" }.joined(separator: ", ") + " — в общие часы действует период, который выше в списке",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(color.opacity(period.enabled ? 0.10 : 0.03)))
        .opacity(period.enabled ? 1 : 0.6)
    }
}

/// A week at a glance, like a calendar's week view: days across the top, time running down each column
/// (00 at the top, 24 at the bottom). Limit periods are coloured blocks, one-shot actions are dots,
/// today is highlighted and carries a "now" line.
private struct WeekCalendar: View {
    let periods: [LimitPeriod]
    let skip: PeriodSkip?
    let tasks: [ScheduledTask]
    let baseLimit: Int?
    let color: (LimitPeriod) -> Color
    private let height: CGFloat = 170
    private let axis: CGFloat = 30

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let weekday = calendar.component(.weekday, from: today)
        let monday = calendar.date(byAdding: .day, value: -((weekday + 5) % 7), to: today) ?? today
        let days = (0..<7).map { calendar.date(byAdding: .day, value: $0, to: monday) ?? monday }
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                Spacer().frame(width: axis)
                ForEach(days, id: \.self) { day in
                    let isToday = day == today
                    Text(ScheduleView.weekdayNames[calendar.component(.weekday, from: day) - 1])
                        .font(.caption.weight(isToday ? .bold : .medium))
                        .foregroundStyle(isToday ? Color.white : Color.secondary)
                        .frame(width: 36, height: 20)
                        .background { if isToday { Capsule().fill(Palette.fans) } }
                        .frame(maxWidth: .infinity)
                }
            }
            HStack(alignment: .top, spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
                        Text(String(format: "%02d", hour)).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                            .offset(y: height * CGFloat(hour) / 24 - 7)
                    }
                }
                .frame(width: axis - 6, height: height, alignment: .topTrailing)
                .padding(.trailing, 6)
                ForEach(days, id: \.self) { day in
                    DayColumn(day: day, isToday: day == today, periods: periods, skip: skip, tasks: tasks, baseLimit: baseLimit, color: color)
                        .frame(maxWidth: .infinity).frame(height: height).padding(.horizontal, 3)
                }
            }
            HStack(spacing: 12) {
                legend(DayColumn.baseColor(baseLimit), baseLimit.map { "основной лимит · \($0)%" } ?? "без лимита")
                ForEach(periods.filter(\.enabled)) { p in legend(color(p), "\(p.name) · \(p.limit)%") }
                if tasks.contains(where: \.enabled) {
                    HStack(spacing: 4) { Circle().fill(.white).overlay(Circle().strokeBorder(.purple, lineWidth: 2)).frame(width: 9, height: 9); Text("разовое действие") }
                }
            }
            .font(.caption)
            .padding(.top, 4)
        }
    }

    private func legend(_ c: Color, _ title: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 10, height: 10); Text(title) }
    }
}

private struct DayColumn: View {
    let day: Date
    let isToday: Bool
    let periods: [LimitPeriod]
    let skip: PeriodSkip?
    let tasks: [ScheduledTask]
    let baseLimit: Int?
    let color: (LimitPeriod) -> Color

    static func baseColor(_ limit: Int?) -> Color { limit == nil ? Color.gray.opacity(0.22) : Color.mint.opacity(0.35) }

    var body: some View {
        let weekday = Calendar.current.component(.weekday, from: day)
        let skipped = skip.flatMap { s in periods.first { $0.id == s.id }.map { p in
            (id: s.id, from: s.until.addingTimeInterval(-Double(p.start == p.end ? 1440 : (p.end - p.start + 1440) % 1440) * 60), until: s.until) } }
        let slots = (0..<96).map { i -> LimitPeriod? in // 15-minute steps; the skipped occurrence shows the main limit
            let date = day.addingTimeInterval(Double(i) * 900)
            let skipNow = skipped.map { date >= $0.from && date < $0.until } ?? false
            return LimitPeriod.active(skipNow ? periods.filter { $0.id != skipped?.id } : periods, at: date)
        }
        let dayTasks = tasks.filter { $0.enabled && $0.weekdays.contains(weekday) }
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    let h = size.height / 96
                    ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6), with: .color(Self.baseColor(baseLimit)))
                    for hour in [6, 12, 18] {
                        ctx.fill(Path(CGRect(x: 0, y: size.height * Double(hour) / 24, width: size.width, height: 0.5)), with: .color(.primary.opacity(0.12)))
                    }
                    // Merge equal neighbouring slots into one block, labelled when it is tall enough.
                    var i = 0
                    while i < slots.count {
                        var j = i
                        while j + 1 < slots.count, slots[j + 1]?.id == slots[i]?.id { j += 1 }
                        let rect = CGRect(x: 0, y: Double(i) * h, width: size.width, height: Double(j - i + 1) * h)
                        if let p = slots[i] {
                            ctx.fill(Path(roundedRect: rect.insetBy(dx: 0, dy: 0.5), cornerRadius: 6), with: .color(color(p)))
                        }
                        if let limit = slots[i]?.limit ?? baseLimit, rect.height > 16 {
                            ctx.draw(Text("\(limit)%").font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundColor(slots[i] == nil ? .secondary : .white), at: CGPoint(x: rect.midX, y: rect.midY))
                        }
                        i = j + 1
                    }
                    if isToday { // "now": a line across the column with a dot at its start, kept inside the column
                        let y = min(max(Date().timeIntervalSince(day) / 86_400 * size.height, 1), size.height - 1)
                        ctx.fill(Path(roundedRect: CGRect(x: 0, y: y - 1, width: size.width, height: 2), cornerRadius: 1), with: .color(.primary))
                        ctx.fill(Path(ellipseIn: CGRect(x: 1, y: y - 3.5, width: 7, height: 7)), with: .color(.primary))
                    }
                }
                ForEach(dayTasks) { task in
                    Circle().fill(.white).overlay(Circle().strokeBorder(.purple, lineWidth: 2)).frame(width: 10, height: 10)
                        .offset(x: g.size.width - 13, y: Double(task.hour * 60 + task.minute) / 1440 * g.size.height - 5)
                        .help(String(format: "%02d:%02d — ", task.hour, task.minute) + task.action.title)
                }
            }
        }
        .opacity(isToday ? 1 : 0.9)
    }
}

struct CommandsView: View {
    private let rows: [(String, String)] = [
        ("full-charge", "Полная зарядка до 100%"), ("pause", "Приостановить зарядку на текущем уровне"),
        ("resume", "Вернуть обычный режим"), ("discharge", "Разрядить до лимита"), ("calibrate", "Запустить калибровку"),
        ("limit/60", "Установить лимит заряда (20–100)"), ("sleep/block", "Запретить сон"), ("sleep/allow", "Разрешить сон"),
        ("lowpower/always", "Энергосбережение: never, always, battery, adapter"),
    ]
    private var cli: String { (Bundle.main.executableURL?.path ?? "PandaFanControl") }
    var body: some View {
        Card(title: "Команды и ярлыки", icon: "command", tint: Palette.system) {
            Text("Команды для «Быстрых команд», Терминала и скриптов").font(.headline)
            Text("В «Быстрых командах» используйте действие «Открыть URL» с адресом ниже или «Запустить shell-скрипт» с командой из второго столбца.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(rows, id: \.0) { row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.1)
                    HStack {
                        Text("pandacontrol://\(row.0)").textSelection(.enabled).font(.system(.caption, design: .monospaced))
                        Text("--battery \(row.0.replacingOccurrences(of: "/", with: " "))").textSelection(.enabled).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                    }
                }
                Divider()
            }
            Text("Получение данных (только Терминал / shell-скрипт): --battery get-level, get-limit, get-state, get-temp").font(.callout)
            Text("Путь к программе: \(cli)").font(.system(.caption, design: .monospaced)).textSelection(.enabled).foregroundStyle(.secondary)
        }
    }
}

struct AppearanceView: View {
    @ObservedObject var battery: BatteryController
    @ObservedObject private var loginItem = LoginItem.shared
    var body: some View {
        Card(title: "Вид и запуск", icon: "paintbrush.fill", tint: Palette.heat) {
            Text("Строка меню").font(.subheadline.bold()).foregroundStyle(.secondary)
            Toggle("Показывать температуру", isOn: $battery.file.appearance.temperatureInMenuBar)
            Toggle("Показывать заряд аккумулятора", isOn: $battery.file.appearance.batteryInMenuBar)
            Divider()
            Toggle("Открывать окно при ручном запуске (при входе в систему Panda стартует только в строке меню)", isOn: $battery.file.appearance.openWindowAtLaunch)
            Toggle("Показывать значок в Dock", isOn: $battery.file.appearance.showDockIcon)
            Toggle("Открывать Panda при входе в систему", isOn: Binding(get: { loginItem.enabled }, set: { loginItem.set($0) }))
            Picker("Оформление", selection: $battery.file.appearance.theme) { Text("Системное").tag(0); Text("Светлое").tag(1); Text("Тёмное").tag(2) }
                .pickerStyle(.segmented).frame(maxWidth: 320)
            Text("Положение окна запоминается автоматически.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The one question asked when the main limit changes while a schedule period is in force
/// (window and menu bar alike): change the period, skip it until it ends, or touch only the main limit.
@MainActor enum LimitPrompt {
    static func change(_ battery: BatteryController, limit: Int? = nil, enabled: Bool? = nil) {
        guard enabled != false, let limit, let question = battery.limitQuestion(limit: limit) else {
            return battery.changeMain(limit: limit, enabled: enabled, how: .mainOnly)
        }
        let alert = NSAlert()
        alert.messageText = question.title
        alert.informativeText = "Основной лимит действует в часы без расписания. Как поступить с текущим периодом?"
        question.choices.forEach { alert.addButton(withTitle: $0.0) }
        alert.addButton(withTitle: "Отмена")
        NSApp.activate(ignoringOtherApps: true)
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        guard question.choices.indices.contains(index) else { return }
        battery.changeMain(limit: limit, enabled: enabled, how: question.choices[index].1)
    }
}

/// Everything about the system helper in one place: what it is for, its state, install or reinstall.
struct HelperPanel: View {
    @ObservedObject var battery: BatteryController
    @State private var installing = false
    @State private var installError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(battery.helperReady ? "Системный помощник установлен" : "Системный помощник не установлен",
                  systemImage: battery.helperReady ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                .font(.headline).foregroundStyle(battery.helperReady ? Color.green : Color.orange)
            Text("Небольшая системная служба, которая выполняет то, на что у обычных приложений нет прав: управляет вентиляторами, записывает лимит заряда, запрещает сон и включает энергосбережение. Мониторинг — температуры, обороты, заряд, процессы — работает и без неё.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let caps = battery.capabilities {
                Text("Оборудование: \(caps.model) · вентиляторов: \(caps.fans) · заряд: \(caps.charge.rawValue) · адаптер: \(caps.adapter.rawValue)")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if Helper.supported {
                HStack {
                    Button(battery.helperReady ? "Переустановить помощника" : "Установить помощника") {
                        installing = true
                        battery.installHelper { installing = false; installError = $0 }
                    }
                    .buttonStyle(.borderedProminent).tint(battery.helperReady ? .gray : .blue)
                    .disabled(installing)
                    if installing { ProgressView().controlSize(.small) }
                }
                Text("macOS попросит пароль администратора. Помощник ставится в /Library/PrivilegedHelperTools и удаляется командами из README.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(Helper.unsupportedText).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let installError { Text(installError).foregroundStyle(.red).font(.caption).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// A soft banner under the window header while the helper is missing: what is locked and how to fix it.
struct HelperBanner: View {
    @ObservedObject var battery: BatteryController
    @State private var showPanel = false
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "shield.lefthalf.filled").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(Helper.supported ? "Установите системного помощника для полноценной работы" : "На этом Mac доступен только мониторинг").font(.callout.weight(.semibold))
                Text(Helper.supported ? "Без него недоступны профили вентиляторов, лимит заряда, расписание, запрет сна и энергосбережение. Температуры, обороты и заряд видны и так."
                                      : Helper.unsupportedText)
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if Helper.supported {
                Button("Установить…") { showPanel = true }.buttonStyle(.borderedProminent).tint(.blue)
                    .popover(isPresented: $showPanel, arrowEdge: .bottom) { HelperPanel(battery: battery).padding(18).frame(width: 380) }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(0.25)))
    }
}

/// Header pill: the helper's state at a glance, its panel one click away.
struct HelperPill: View {
    @ObservedObject var battery: BatteryController
    @State private var showPanel = false
    var body: some View {
        Button { showPanel = true } label: {
            Label(battery.helperMissing ? "Нужен помощник" : "Помощник", systemImage: battery.helperMissing ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill((battery.helperMissing ? Color.orange : Color.green).opacity(0.16)))
                .foregroundStyle(battery.helperMissing ? Color.orange : Color.green)
        }
        .buttonStyle(.plain)
        .help("Системный помощник: состояние, установка и переустановка")
        .popover(isPresented: $showPanel, arrowEdge: .bottom) { HelperPanel(battery: battery).padding(18).frame(width: 380) }
    }
}
