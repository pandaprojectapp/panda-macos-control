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
        _ = SystemMonitor.cpuLoad()
        Thread.sleep(forTimeInterval: 0.3)
        if let load = SystemMonitor.cpuLoad() { precondition((0...100).contains(load)) }
        precondition(SystemMonitor.memorySummary()?.contains("ГБ") == true)
        precondition((SystemMonitor.read()?.processes.count ?? 0) > 50)
        print("Тесты монитора процессов пройдены")
    }
}
