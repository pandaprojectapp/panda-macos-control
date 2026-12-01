import Foundation
import Darwin
import SMCReader

// Read-only status and explicit administrator recovery.
enum FanTrial {
    static func status() -> Int32 {
        let sample = Telemetry.read()
        for sensor in sample.sensors.sorted(by: { $0.id < $1.id }) {
            print("\(sensor.id) · \(sensor.name): \(String(format: "%.1f °C", sensor.temperature))")
        }
        func reading(_ value: Int?) -> String { value.map(String.init) ?? "—" }
        for fan in sample.fans {
            let mode = fan.mode == 0 ? "macOS" : fan.mode == 1 ? "ручной" : "неизвестен"
            print("Вентилятор \(fan.id + 1): \(reading(fan.rpm)) RPM, цель SMC \(reading(fan.target)), диапазон \(reading(fan.minimum))–\(reading(fan.maximum)), режим: \(mode)")
        }
        return sample.fans.isEmpty ? fail("Не удалось прочитать данные вентиляторов.") : 0
    }

    static func restoreAutomatic() -> Int32 {
        guard geteuid() == 0 else { return fail("Для возврата в режим macOS нужен запуск через sudo.") }
        guard supportedModel() else { return fail("Возврат поддерживается только на MacBookPro16,1.") }
        let connection = panda_smc_open()
        guard connection != 0 else { return fail("Не удалось открыть AppleSMC.") }
        defer { panda_smc_close(connection) }
        let fans = Telemetry.read(connection: connection).fans
        guard fans.map(\.id) == [0, 1] else { return fail("Не удалось обнаружить оба вентилятора.") }
        let unresolved = restoreAutomatic(connection: connection, ids: fans.map(\.id))
        guard unresolved.isEmpty else {
            return fail("Не удалось подтвердить режим macOS для: \(unresolved.map { "вентилятор \($0 + 1)" }.joined(separator: ", ")). Перезагрузи Mac и снова проверь режим.")
        }
        print("Подтверждено: оба вентилятора в режиме macOS.")
        return status()
    }

    private static func restoreAutomatic(connection: UInt32, ids: [Int]) -> [Int] {
        for _ in 0..<3 {
            let modes = Telemetry.read(connection: connection).fans
            for id in ids where modes.first(where: { $0.id == id })?.mode != 0 {
                _ = panda_smc_set_fan_mode(connection, UInt32(id), false)
            }
            // A single immediate read can precede the controller's mode transition.
            Thread.sleep(forTimeInterval: 0.5)
        }
        let final = Telemetry.read(connection: connection).fans
        return ids.filter { id in final.first(where: { $0.id == id })?.mode != 0 }
    }

    private static func supportedModel() -> Bool {
        var length = 0
        guard sysctlbyname("hw.model", nil, &length, nil, 0) == 0, (1...128).contains(length) else { return false }
        var model = [CChar](repeating: 0, count: length)
        return sysctlbyname("hw.model", &model, &length, nil, 0) == 0 &&
            model.last == 0 && String(cString: model) == "MacBookPro16,1"
    }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return 1
    }
}
