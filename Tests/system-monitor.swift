import Foundation

// swiftc Tests/system-monitor.swift Sources/App/SystemMonitor.swift -o .build/system-monitor-tests && .build/system-monitor-tests
@main enum SystemMonitorTests {
    static func main() {
        let input = """
          10 113,5 2097152 Google Chrome Helper
          11   1.0  921600 Other process
          42   2.0    3072 ps
           0   5.0  102400 kernel_task
        garbage line
        """
        guard let sample = SystemMonitor.parse(input, samplerPID: 42) else { fatalError("No sample parsed") }
        precondition(sample.processes.map(\.id) == [10, 11, 0])
        precondition(sample.processes[0].name == "Google Chrome Helper")
        precondition(sample.processes[0].cpu == 113.5)
        precondition(sample.processes[0].memory == "2.0G" && sample.processes[1].memory == "900M")
        precondition(sample.processes[0].memoryBytes > sample.processes[1].memoryBytes)
        precondition(SystemMonitor.parse("", samplerPID: 42) == nil)
        let mbp = "MacBookPro16,1"
        precondition(BatterySnapshot.adapterProblem(watts: 96, voltage: 20, model: mbp) == nil)
        precondition(BatterySnapshot.adapterProblem(watts: 94, voltage: 20, model: mbp) == nil) // reported a bit below the label
        precondition(BatterySnapshot.adapterProblem(watts: 87, voltage: 20, model: mbp)?.contains("слабее") == true)
        precondition(BatterySnapshot.adapterProblem(watts: 45, voltage: 20, model: mbp)?.contains("слишком слабый") == true)
        precondition(BatterySnapshot.adapterProblem(watts: 18, voltage: 9, model: mbp)?.contains("9 В") == true)
        precondition(BatterySnapshot.adapterProblem(watts: 30, voltage: 20, model: "MacBookAir9,1") == nil)
        precondition(BatterySnapshot.adapterProblem(watts: nil, voltage: nil, model: mbp) == nil)
        _ = SystemMonitor.cpuLoad()
        Thread.sleep(forTimeInterval: 0.3)
        if let load = SystemMonitor.cpuLoad() { precondition((0...100).contains(load)) }
        precondition(SystemMonitor.memorySummary()?.contains("ГБ") == true)
        precondition((SystemMonitor.read()?.processes.count ?? 0) > 50)
        let memory = SystemMonitor.memoryUsage()!
        precondition(memory.used > 0 && memory.used <= memory.total && memory.app >= 0)
        let gpus = GPUMonitor.read()
        for gpu in gpus {
            print(gpu.name, gpu.integrated ? "встроенная" : "дискретная", gpu.utilization.map { "\($0)%" } ?? "—",
                  gpu.memoryUsed.map { "\(Int($0 / 1_048_576)) МБ" } ?? "—", gpu.memoryTotal.map { "из \(Int($0 / 1_048_576)) МБ" } ?? "")
            precondition(gpu.utilization.map { (0...100).contains($0) } ?? true)
        }
        precondition(Set(gpus.map(\.id)).count == gpus.count)
        print("Тесты монитора процессов пройдены")
    }
}
