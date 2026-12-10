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
        precondition(BatterySnapshot.adapterProblem(watts: 70, voltage: 20, model: "Mac17,2") == nil)
        precondition(BatterySnapshot.adapterProblem(watts: 60, voltage: 20, model: "Mac17,2")?.contains("слабее") == true)
        precondition(BatterySnapshot.adapterProblem(watts: 30, voltage: 20, model: "Mac17,2")?.contains("слишком слабый") == true)
        precondition(BatterySnapshot.adapterProblem(watts: nil, voltage: nil, model: mbp) == nil)

        // AppleSmartBattery nested BatteryData and temperature decoding (Intel dK vs Apple Silicon centi-C)
        var armBattery = BatterySnapshot(level: 40, pluggedIn: false, charging: false)
        armBattery.applyBatteryProperties(
            ["CycleCount": 87, "BatteryData": ["DesignCapacity": 6249, "AppleRawMaxCapacity": 6296, "AppleRawCurrentCapacity": 2410]],
            packData: ["Temperature": 3229, "PermanentFailureStatus": 0]
        )
        precondition(armBattery.cycles == 87 && armBattery.designCapacity == 6249 && armBattery.fullCapacity == 6296)
        precondition(armBattery.rawLevel == 38)
        precondition(armBattery.temperature.map { abs($0 - 32.29) < 0.01 } == true)
        precondition(armBattery.condition == "Нормальное")

        var degradedBattery = BatterySnapshot(level: 50, pluggedIn: false, charging: false)
        degradedBattery.applyBatteryProperties(
            ["BatteryData": ["DesignCapacity": 6249, "AppleRawMaxCapacity": 4500]],
            packData: ["PermanentFailureStatus": 0]
        )
        precondition(degradedBattery.healthPercent == 72)
        precondition(degradedBattery.condition == "Требует обслуживания")

        var failedBattery = BatterySnapshot(level: 50, pluggedIn: false, charging: false)
        failedBattery.applyBatteryProperties(
            ["BatteryData": ["DesignCapacity": 6249, "AppleRawMaxCapacity": 6249]],
            packData: ["PermanentFailureStatus": 1]
        )
        precondition(failedBattery.condition == "Требует обслуживания")

        var presetConditionBattery = BatterySnapshot(level: 50, pluggedIn: false, charging: false)
        presetConditionBattery.condition = "Удовлетворительное"
        presetConditionBattery.applyBatteryProperties(
            ["BatteryData": ["DesignCapacity": 6249, "AppleRawMaxCapacity": 6249]],
            packData: ["PermanentFailureStatus": 0]
        )
        precondition(presetConditionBattery.condition == "Удовлетворительное")

        var intelBattery = BatterySnapshot(level: 50, pluggedIn: true, charging: true)
        intelBattery.applyBatteryProperties(["Temperature": 3054, "DesignCapacity": 8790, "AppleRawMaxCapacity": 8000, "AppleRawCurrentCapacity": 4000])
        precondition(intelBattery.temperature.map { abs($0 - 32.25) < 0.05 } == true)
        precondition(intelBattery.rawLevel == 50)

        var smcFallbackBattery = BatterySnapshot(level: 50, pluggedIn: false, charging: false)
        smcFallbackBattery.applyBatteryProperties([:], smcTemp: 31.4)
        precondition(smcFallbackBattery.temperature == 31.4)

        var rawConnectedBattery = BatterySnapshot(level: 61, pluggedIn: false, charging: false)
        rawConnectedBattery.applyBatteryProperties(["AppleRawExternalConnected": true])
        precondition(rawConnectedBattery.physicallyConnected)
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
