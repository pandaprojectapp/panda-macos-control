import SwiftUI

struct ProcessMonitorView: View {
    @State private var snapshot: SystemSnapshot?
    @State private var order = [KeyPathComparator(\ProcessRow.cpu, order: .reverse)]
    @State private var search = ""
    @State private var unavailable = false
    @State private var page = 0
    private let pageSize = 40

    private var rows: [ProcessRow] {
        (snapshot?.processes ?? []).filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || String($0.id).contains(search)
        }.sorted(using: order + [KeyPathComparator(\ProcessRow.id)])
    }

    var body: some View {
        PandaCard(title: "Процессы", icon: "cpu", tint: Palette.system) {
            HStack {
                Spacer()
                TextField("Поиск по имени или PID", text: $search).frame(width: 230)
            }
            HStack {
                Label(snapshot?.cpu.map { String(format: "CPU: %.1f%%", $0) } ?? "CPU: —", systemImage: "cpu").fontWeight(.semibold)
                RangeBar(value: snapshot?.cpu ?? 0, range: 0...100, tint: Palette.system).frame(width: 160)
                Spacer()
                Text(snapshot?.memory.map { "Память: " + $0 } ?? "Память: —")
            }.foregroundStyle(.secondary)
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
                Text("CPU % процесса — среднее за последние секунды; 100% = одно полностью занятое логическое ядро")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { page = currentPage - 1 } label: { Image(systemName: "chevron.left") }
                    .disabled(currentPage == 0).help("Предыдущая страница")
                Text("\(currentPage + 1) / \(pageCount) · \(filtered.count) процессов").monospacedDigit()
                Button { page = currentPage + 1 } label: { Image(systemName: "chevron.right") }
                    .disabled(currentPage + 1 >= pageCount).help("Следующая страница")
            }
        }
        .padding(16)
        .onChange(of: search) { _ in page = 0 }
        .onChange(of: order) { _ in page = 0 }
        .task {
            while !Task.isCancelled {
                let sample = await Task.detached(priority: .utility) { SystemMonitor.read() }.value
                guard !Task.isCancelled else { break }
                snapshot = sample
                unavailable = sample == nil
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
}
