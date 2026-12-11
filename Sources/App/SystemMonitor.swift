import Foundation
import IOKit.ps
import IOKit

struct ProcessRow: Identifiable {
    let id: Int
    let name: String
    let cpu: Double
    let memory: String

    var memoryBytes: Double {
        guard let unit = memory.last else { return -1 }
        let power = Array("BKMGTPE").firstIndex(of: unit)
        guard let power, let amount = Double(memory.dropLast()) else { return Double(memory) ?? -1 }
        return amount * pow(1024, Double(power))
    }
}

struct SystemSnapshot {
    var cpu: Double?
    var memory: String?
    var memoryUsage: MemoryUsage?
    var gpus: [GPUSample] = []
    var processes: [ProcessRow] = []
}

/// Activity Monitor style memory split, bytes.
struct MemoryUsage {
    let total: Double, app: Double, wired: Double, compressed: Double, cached: Double, swap: Double
    var used: Double { app + wired + compressed }
}

struct GPUSample: Identifiable {
    let id: UInt64
    let name: String
    let integrated: Bool
    let utilization: Double?
    /// Discrete: VRAM in use. Integrated: shared system memory in use.
    let memoryUsed: Double?
    let memoryTotal: Double?
}

enum GPUMonitor {
    /// Reads only the "PerformanceStatistics" property of each IOAccelerator: passive, does not wake a sleeping dGPU.
    static func read() -> [GPUSample] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [GPUSample] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var id: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &id)
            guard !result.contains(where: { $0.id == id }),
                  let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] else { continue }
            func parent(_ key: String) -> Any? {
                IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
            }
            let modelValue = parent("model")
            let model = (modelValue as? String)
                ?? (modelValue as? Data).map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .controlCharacters) }
            let vramMB = (parent("VRAM,totalMB") as? NSNumber)?.doubleValue
            let className = IOObjectCopyClass(service).map { $0.takeRetainedValue() as String } ?? ""
            let integrated = vramMB == nil || className.hasPrefix("Intel") || className.hasPrefix("AGX")
            // Driver counters are unsigned and occasionally wrap; anything outside 0...1 TiB is noise.
            func number(_ key: String) -> Double? { (stats[key] as? NSNumber).map { Double($0.int64Value) }.flatMap { (0...1_099_511_627_776).contains($0) ? $0 : nil } }
            let used = integrated ? (number("inUseSysMemoryBytes") ?? number("In use system memory")) : number("inUseVidMemoryBytes")
            result.append(GPUSample(id: id, name: model ?? (integrated ? "Встроенная графика" : "Дискретная графика"), integrated: integrated,
                                    utilization: number("Device Utilization %").map { min(100, max(0, $0)) },
                                    memoryUsed: used, memoryTotal: integrated ? nil : vramMB.map { $0 * 1_048_576 }))
        }
        return result.sorted { $0.integrated && !$1.integrated }
    }
}

struct BatterySnapshot {
    let level: Int
    let pluggedIn: Bool
    let charging: Bool?
    var temperature: Double? = nil
    var cycles: Int? = nil
    var designCapacity: Int? = nil
    var fullCapacity: Int? = nil
    var adapterWatts: Int? = nil
    var batteryWatts: Double? = nil
    var physicallyConnected = false
    var rawLevel: Int? = nil
    /// The SMC compares BCLM with raw capacity, which can sit a few points below the macOS percentage.
    var controlLevel: Int { rawLevel ?? level }
    var minutesToFull: Int? = nil
    var minutesToEmpty: Int? = nil
    var condition: String? = nil
    var adapterVoltage: Double? = nil
    var adapterCurrent: Double? = nil

    /// Warning when the connected charger cannot power this Mac properly; nil when it is fine or unknown.
    var adapterProblem: String? {
        guard physicallyConnected else { return nil }
        return Self.adapterProblem(watts: adapterWatts, voltage: adapterVoltage, model: Self.model)
    }

    /// Stock charger watts of Intel and Apple Silicon MacBooks. Unknown models fall back to 30 W, the smallest Apple charger.
    static let stockWatts: [String: Int] = [
        // Intel MacBooks
        "MacBookPro16,1": 96, "MacBookPro16,4": 96, "MacBookPro15,1": 87, "MacBookPro15,3": 87,
        "MacBookPro16,2": 61, "MacBookPro16,3": 61, "MacBookPro15,2": 61, "MacBookPro15,4": 61,
        "MacBookPro14,3": 87, "MacBookPro14,2": 61, "MacBookPro14,1": 61, "MacBookPro13,3": 87,
        "MacBookPro13,2": 61, "MacBookPro13,1": 61, "MacBookAir8,1": 30, "MacBookAir8,2": 30, "MacBookAir9,1": 30,
        // Apple Silicon MacBook Air
        "MacBookAir10,1": 30, "Mac14,2": 30, "Mac14,15": 35, "Mac15,12": 30, "Mac15,13": 35, "Mac16,12": 30, "Mac16,13": 35,
        // Apple Silicon MacBook Pro 13/14" (base M-series)
        "MacBookPro17,1": 61, "Mac14,7": 67, "Mac15,3": 70, "Mac16,1": 70, "Mac17,2": 70,
        // Apple Silicon MacBook Pro 14" (Pro/Max)
        "MacBookPro18,3": 96, "MacBookPro18,4": 96, "Mac14,5": 96, "Mac14,9": 96,
        "Mac15,6": 96, "Mac15,8": 96, "Mac15,10": 96, "Mac16,6": 96, "Mac16,8": 96,
        // Apple Silicon MacBook Pro 16" (Pro/Max)
        "MacBookPro18,1": 140, "MacBookPro18,2": 140, "Mac14,6": 140, "Mac14,10": 140,
        "Mac15,7": 140, "Mac15,9": 140, "Mac15,11": 140, "Mac16,5": 140, "Mac16,7": 140,
    ]

    static func adapterProblem(watts: Int?, voltage: Double?, model: String) -> String? {
        guard let watts, watts > 0 else { return nil }
        let stock = stockWatts[model] ?? 30
        // USB-C chargers that only offer 5/9/12 V cannot feed a MacBook: it charges barely or not at all.
        if let voltage, voltage > 0, voltage < 14 {
            // Often a capable charger: the fast-charge handshake (Power Delivery) failed, usually because of the cable or port.
            return String(format: "Mac договорился с адаптером только о %.0f В (нужно 15–20 В), зарядка почти не идёт. Если блок мощный, чаще всего виноват кабель без Power Delivery или порт блока: попробуйте другой кабель USB-C ↔ USB-C, основной порт блока, отключите от блока другие устройства и переподключите. Нужен блок USB-C PD на %d Вт или больше.", voltage, stock)
        }
        if Double(watts) < Double(stock) * 0.6 {
            return "Адаптер на \(watts) Вт слишком слабый (штатный — \(stock) Вт): под нагрузкой Mac будет разряжаться даже на зарядке."
        }
        if watts < stock - 5 {
            return "Адаптер на \(watts) Вт слабее штатного (\(stock) Вт): заряд идёт медленнее, а под тяжёлой нагрузкой может падать."
        }
        return nil
    }

    static let model: String = {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var raw = [CChar](repeating: 0, count: max(size, 1))
        return sysctlbyname("hw.model", &raw, &size, nil, 0) == 0 ? String(cString: raw) : ""
    }()

    var healthPercent: Int? {
        guard let designCapacity, designCapacity > 0, let fullCapacity else { return nil }
        return Int((100 * Double(fullCapacity) / Double(designCapacity)).rounded())
    }

    mutating func applyBatteryProperties(_ data: [String: Any], packData: [String: Any]? = nil, smcTemp: Double? = nil) {
        let nested = data["BatteryData"] as? [String: Any]
        func intVal(_ key: String) -> Int? { (data[key] as? Int) ?? (nested?[key] as? Int) }

        // Intel exposes decikelvin (2532...3732) at the top level; Apple Silicon exposes centidegrees C inside AppleSmartBatteryPack.
        if let raw = data["Temperature"] as? Int, (2532...3732).contains(raw) {
            temperature = Double(raw) / 10 - 273.15
        } else if let raw = (packData?["Temperature"] as? Int) ?? (nested?["Temperature"] as? Int), (500...8500).contains(raw) {
            temperature = Double(raw) / 100.0
        } else if let smcTemp, (1...85).contains(smcTemp) {
            temperature = smcTemp
        }

        if let current = intVal("AppleRawCurrentCapacity"), let maximum = intVal("AppleRawMaxCapacity"),
           maximum > 0, (0...maximum).contains(current) {
            rawLevel = Int((100 * Double(current) / Double(maximum)).rounded())
        }
        cycles = intVal("CycleCount")
        designCapacity = intVal("DesignCapacity")
        fullCapacity = intVal("AppleRawMaxCapacity")
        if condition == nil {
            let permanentFailure = (data["PermanentFailureStatus"] as? Int)
                ?? (packData?["PermanentFailureStatus"] as? Int)
                ?? (nested?["PermanentFailureStatus"] as? Int)
            if let permanentFailure, permanentFailure != 0 {
                condition = "Требует обслуживания"
            } else if let health = healthPercent {
                condition = health >= 80 ? "Нормальное" : "Требует обслуживания"
            } else if permanentFailure == 0 {
                condition = "Нормальное"
            }
        }

        let adapter = data["AdapterDetails"] as? [String: Any]
        adapterWatts = adapter?["Watts"] as? Int
        adapterVoltage = (adapter?["AdapterVoltage"] as? Int).map { Double($0) / 1000 }
        adapterCurrent = (adapter?["Current"] as? Int).map { Double($0) / 1000 }
        let rawExternal = data["AppleRawExternalConnected"] as? Bool == true
        physicallyConnected = pluggedIn || rawExternal || (data["ExternalChargeCapable"] as? Bool == true && adapterWatts != nil)
        if let voltage = data["Voltage"] as? NSNumber, let amperage = data["InstantAmperage"] as? NSNumber {
            let watts = Double(voltage.int64Value) * Double(amperage.int64Value) / 1_000_000
            if (-250...250).contains(watts) { batteryWatts = watts }
        }
    }

    static func read(smcTemp: Double? = nil) -> Self? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [AnyObject] else { return nil }
        for source in sources {
            guard let values = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  values[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = values[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = values[kIOPSMaxCapacityKey] as? Int,
                  maximum > 0, (0...maximum).contains(current) else { continue }
            var reading = Self(level: Int((100 * Double(current) / Double(maximum)).rounded()),
                               pluggedIn: values[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                               charging: values[kIOPSIsChargingKey] as? Bool)
            reading.physicallyConnected = reading.pluggedIn
            reading.minutesToFull = values[kIOPSTimeToFullChargeKey] as? Int
            reading.minutesToEmpty = values[kIOPSTimeToEmptyKey] as? Int
            reading.condition = (values[kIOPSBatteryHealthKey] as? String).map { ["Good": "Нормальное", "Fair": "Удовлетворительное", "Poor": "Требует обслуживания"][$0] ?? $0 }
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            if service != 0 {
                defer { IOObjectRelease(service) }
                var properties: Unmanaged<CFMutableDictionary>?
                if IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                   let data = properties?.takeRetainedValue() as? [String: Any] {
                    let packData = readPackBatteryData(from: service)
                    reading.applyBatteryProperties(data, packData: packData, smcTemp: smcTemp)
                }
            } else if let smcTemp, (1...85).contains(smcTemp) {
                reading.temperature = smcTemp
            }
            return reading
        }
        return nil
    }

    private static func readPackBatteryData(from smartBattery: io_service_t) -> [String: Any]? {
        var childIterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(smartBattery, kIOServicePlane, &childIterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(childIterator) }
        while case let child = IOIteratorNext(childIterator), child != 0 {
            defer { IOObjectRelease(child) }
            guard IOObjectConformsTo(child, "AppleSmartBatteryPack") != 0 else { continue }
            var packProps: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(child, &packProps, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                  let dict = packProps?.takeRetainedValue() as? [String: Any] else { continue }
            if let batteryData = dict["BatteryData"] as? [String: Any] { return batteryData }
            return dict
        }
        return nil
    }
}

enum SystemMonitor {
    /// `ps` sees every process (including system ones) for ~0.05 s of CPU; `top -l 2` cost ~1.1 s per refresh.
    /// Whole-machine numbers only (kernel counters, no subprocess): what the resource cards need.
    static func readResources() -> SystemSnapshot {
        var snapshot = SystemSnapshot()
        snapshot.cpu = cpuLoad()
        snapshot.memoryUsage = memoryUsage()
        snapshot.memory = memorySummary()
        snapshot.gpus = GPUMonitor.read()
        return snapshot
    }

    static func read() -> SystemSnapshot? {
        let ps = Process()
        let pipe = Pipe()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-Aceo", "pid=,pcpu=,rss=,comm="]
        ps.standardOutput = pipe
        ps.standardError = FileHandle.nullDevice
        do { try ps.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        guard ps.terminationStatus == 0, let parsed = parse(String(decoding: data, as: UTF8.self), samplerPID: Int(ps.processIdentifier)) else { return nil }
        var snapshot = readResources()
        snapshot.processes = parsed.processes
        return snapshot
    }

    /// Parses `ps -Aceo pid=,pcpu=,rss=,comm=` (rss in KiB).
    static func parse(_ text: String, samplerPID: Int) -> SystemSnapshot? {
        var snapshot = SystemSnapshot()
        for line in text.split(separator: "\n") {
            let fields = line.split(maxSplits: 3, whereSeparator: \.isWhitespace)
            guard fields.count == 4, let pid = Int(fields[0]), pid != samplerPID,
                  let cpu = Double(fields[1].replacingOccurrences(of: ",", with: ".")), cpu.isFinite, cpu >= 0,
                  let rss = Double(fields[2]) else { continue }
            snapshot.processes.append(ProcessRow(id: pid, name: fields[3].trimmingCharacters(in: .whitespaces), cpu: cpu, memory: size(kib: rss)))
        }
        return snapshot.processes.isEmpty ? nil : snapshot
    }

    /// "532M"-style text that ProcessRow.memoryBytes can sort on.
    static func size(kib: Double) -> String {
        kib >= 1_048_576 ? String(format: "%.1fG", kib / 1_048_576) : kib >= 1024 ? String(format: "%.0fM", kib / 1024) : String(format: "%.0fK", kib)
    }

    private static var previousTicks: [UInt32]?
    private static let lock = NSLock()
    /// Whole-machine CPU busy % since the previous call (Activity Monitor style).
    static func cpuLoad() -> Double? {
        lock.lock(); let primed = previousTicks != nil; lock.unlock()
        if !primed { _ = cpuTicks().map { t in lock.lock(); previousTicks = t; lock.unlock() }; usleep(250_000) } // first open shows a number, not "—"
        guard let ticks = cpuTicks() else { return nil }
        lock.lock(); let previous = previousTicks; previousTicks = ticks; lock.unlock()
        guard let old = previous else { return nil }
        let delta = zip(ticks, old).map { Double($0 &- $1) }
        let total = delta.reduce(0, +)
        return total > 0 ? 100 * (total - delta[2]) / total : nil
    }

    private static func cpuTicks() -> [UInt32]? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) } }
        guard result == KERN_SUCCESS else { return nil }
        return [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3] // user, system, idle, nice
    }

    static func memoryUsage() -> MemoryUsage? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) } }
        guard result == KERN_SUCCESS else { return nil }
        let page = Double(vm_kernel_page_size)
        var swap = xsw_usage(), size = MemoryLayout<xsw_usage>.size
        let swapUsed = sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 ? Double(swap.xsu_used) : 0
        return MemoryUsage(total: Double(ProcessInfo.processInfo.physicalMemory),
                           app: Double(stats.internal_page_count &- stats.purgeable_count) * page,
                           wired: Double(stats.wire_count) * page,
                           compressed: Double(stats.compressor_page_count) * page,
                           cached: Double(UInt64(stats.external_page_count) + UInt64(stats.purgeable_count)) * page,
                           swap: swapUsed)
    }

    static func memorySummary() -> String? {
        memoryUsage().map { String(format: "%.1f ГБ занято из %.0f ГБ", $0.used / 1_073_741_824, $0.total / 1_073_741_824) }
    }
}
