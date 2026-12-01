import SwiftUI
import Charts

struct ProcessMonitorView: View {
    @State private var snapshot: SystemSnapshot?
    @State private var order = [KeyPathComparator(\ProcessRow.cpu, order: .reverse)]
    @State private var search = ""
    @State private var unavailable = false
    @State private var page = 0
    @State private var history: [ResourcePoint] = []
    /// The process list costs a `ps` run per refresh, so it is off until asked for.
    @State private var showProcesses = false
    private let pageSize = 40

    private var rows: [ProcessRow] {
        (snapshot?.processes ?? []).filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || String($0.id).contains(search)
        }.sorted(using: order + [KeyPathComparator(\ProcessRow.id)])
    }

    var body: some View {
      VStack(spacing: 14) {
        ResourceCards(snapshot: snapshot, history: history)
        if !showProcesses {
            Button { showProcesses = true } label: { Label("Показать процессы", systemImage: "list.bullet.rectangle") }
                .controlSize(.large)
                .help("Список процессов обновляется каждые 2 секунды и немного нагружает Mac, поэтому по умолчанию скрыт")
            Spacer(minLength: 0)
        } else {
        PandaCard(title: "Процессы", icon: "list.bullet.rectangle", tint: Palette.system, stretch: true) {
            if unavailable { Text("Не удалось обновить показатели.").foregroundStyle(.orange) }
            let filtered = rows
            let pageCount = max(1, (filtered.count + pageSize - 1) / pageSize)
            let currentPage = min(page, pageCount - 1)
            let visible = Array(filtered.dropFirst(currentPage * pageSize).prefix(pageSize))
            Table(visible, sortOrder: $order) {
                TableColumn("Процесс", value: \.name)
                TableColumn("PID", value: \.id) { Text(String($0.id)).monospacedDigit() }.width(70)
                TableColumn("CPU %", value: \.cpu) { Text(String(format: "%.1f", $0.cpu)).monospacedDigit() }.width(90)
                TableColumn("Память", value: \.memoryBytes) { Text($0.memory).monospacedDigit() }.width(110)
            }
            .scrollContentBackground(.hidden)
            HStack {
                TextField("Поиск по имени или PID", text: $search).frame(width: 220)
                Text("100% = одно ядро").font(.caption).foregroundStyle(.secondary)
                    .help("CPU % процесса — среднее за последние секунды; 100% = одно полностью занятое логическое ядро")
                Spacer()
                Button { page = currentPage - 1 } label: { Image(systemName: "chevron.left") }
                    .disabled(currentPage == 0).help("Предыдущая страница")
                Text("\(currentPage + 1) / \(pageCount) · \(filtered.count) процессов").monospacedDigit()
                Button { page = currentPage + 1 } label: { Image(systemName: "chevron.right") }
                    .disabled(currentPage + 1 >= pageCount).help("Следующая страница")
                Button("Скрыть") { showProcesses = false; snapshot?.processes = [] }
            }
        }
        }
      }
        .padding(16)
        .onChange(of: search) { _ in page = 0 }
        .onChange(of: order) { _ in page = 0 }
        .task(id: showProcesses) {
            while !Task.isCancelled {
                let withProcesses = showProcesses
                let sample = await Task.detached(priority: .utility) { withProcesses ? SystemMonitor.read() : SystemMonitor.readResources() }.value
                guard !Task.isCancelled else { break }
                snapshot = sample
                unavailable = sample == nil
                if let sample { history.append(ResourcePoint(sample)); if history.count > 60 { history.removeFirst(history.count - 60) } }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
}

/// One 2-second sample for the resource charts (last 2 minutes are kept).
struct ResourcePoint: Identifiable {
    let id = Date()
    let cpu: Double, memory: Double, integrated: Double, discrete: Double, vram: Double
    init(_ s: SystemSnapshot) {
        cpu = s.cpu ?? 0
        memory = s.memoryUsage.map { 100 * $0.used / $0.total } ?? 0
        let igpu = s.gpus.first { $0.integrated }, dgpu = s.gpus.first { !$0.integrated }
        integrated = igpu?.utilization ?? 0
        discrete = dgpu?.utilization ?? 0
        vram = dgpu.flatMap { gpu in gpu.memoryTotal.map { 100 * (gpu.memoryUsed ?? 0) / $0 } } ?? 0
    }
}

private func gb(_ bytes: Double) -> String { String(format: "%.1f ГБ", bytes / 1_073_741_824) }
private func mb(_ bytes: Double) -> String { bytes >= 1_073_741_824 ? gb(bytes) : String(format: "%.0f МБ", bytes / 1_048_576) }

struct ResourceCards: View {
    let snapshot: SystemSnapshot?
    let history: [ResourcePoint]

    var body: some View {
        let memory = snapshot?.memoryUsage
        let igpu = snapshot?.gpus.first { $0.integrated }
        let dgpu = snapshot?.gpus.first { !$0.integrated }
        HStack(alignment: .top, spacing: 12) {
            card("Процессор", "cpu", Palette.system, .purple, value: snapshot?.cpu.map { String(format: "%.0f%%", $0) } ?? "—", key: \.cpu) {
                Text("\(ProcessInfo.processInfo.activeProcessorCount) логических ядер").font(.caption).foregroundStyle(.secondary)
            }
            card("Память", "memorychip", Palette.battery, .mint, value: memory.map { gb($0.used) } ?? "—", key: \.memory) {
                if let m = memory {
                    MemoryBar(usage: m)
                    (Text("● ").foregroundColor(.mint) + Text("прил. ") + Text("● ").foregroundColor(.orange) + Text("ядро ") + Text("● ").foregroundColor(.purple) + Text("сжато"))
                        .font(.caption2).foregroundStyle(.secondary)
                    Text("из \(gb(m.total)) · кэш \(gb(m.cached))" + (m.swap > 0 ? " · своп \(gb(m.swap))" : "")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if let igpu {
                card(igpu.name, "display", Palette.fans, .cyan, value: igpu.utilization.map { String(format: "%.0f%%", $0) } ?? "—", key: \.integrated) {
                    Text("Встроенная · общая память \(igpu.memoryUsed.map(mb) ?? "—")").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text("Видео декодирует отдельный блок, не входит в %").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        .help("Проценты — загрузка 3D-ядра. Видео (YouTube, фильмы) аппаратно декодирует отдельный блок Quick Sync / VideoToolbox; macOS не сообщает его загрузку, поэтому при просмотре 4K график может оставаться низким.")
                }
            }
            if let dgpu {
                card(dgpu.name, "cpu.fill", Palette.heat, .orange, value: dgpu.utilization.map { String(format: "%.0f%%", $0) } ?? "спит", key: \.discrete) {
                    if let total = dgpu.memoryTotal {
                        RangeBar(value: dgpu.memoryUsed ?? 0, range: 0...total, tint: Palette.heat)
                        Text("Видеопамять \(mb(dgpu.memoryUsed ?? 0)) из \(mb(total))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if dgpu.utilization == nil {
                        Text("macOS выключила карту ради экономии").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func card<Extra: View>(_ title: String, _ icon: String, _ tint: LinearGradient, _ line: Color, value: String,
                                   key: KeyPath<ResourcePoint, Double>, @ViewBuilder extra: () -> Extra) -> some View {
        PandaCard(title: title, icon: icon, tint: tint, stretch: true) {
            Text(value).font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
            Chart(history) { point in
                AreaMark(x: .value("Время", point.id), y: .value("%", point[keyPath: key]))
                    .foregroundStyle(LinearGradient(colors: [line.opacity(0.45), line.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Время", point.id), y: .value("%", point[keyPath: key])).foregroundStyle(line)
            }
            .chartYScale(domain: 0...100).chartXAxis(.hidden).chartYAxis(.hidden)
            .frame(height: 36)
            extra()
        }
    }
}

/// Stacked bar: apps / wired / compressed, like Activity Monitor's memory pressure split.
struct MemoryBar: View {
    let usage: MemoryUsage
    var body: some View {
        GeometryReader { g in
            HStack(spacing: 1) {
                ForEach([(usage.app, Color.mint), (usage.wired, Color.orange), (usage.compressed, Color.purple)], id: \.1) { part in
                    Rectangle().fill(part.1).frame(width: max(0, g.size.width * part.0 / max(usage.total, 1)))
                }
                Spacer(minLength: 0)
            }
            .background(Color.primary.opacity(0.12))
            .clipShape(Capsule())
        }
        .frame(height: 8)
        .help("Приложения \(gb(usage.app)) · Ядро \(gb(usage.wired)) · Сжато \(gb(usage.compressed))")
    }
}
