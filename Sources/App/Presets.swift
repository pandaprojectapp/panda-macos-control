import Foundation

enum PresetMode: String, Codable, CaseIterable { case autoRange, manualCurve
    var title: String { self == .autoRange ? "Авто" : "Ручная настройка кривой" }
}
struct Preset: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var mode: PresetMode = .autoRange
    var sensorID: String?
    var fixedRPM: Int = 2000
    var minimumTemperature: Double = 45
    var maximumTemperature: Double = 85
    var minimumRPM: Int = 2000
    var maximumRPM: Int = 5000
    var minimums: [Int?]
    var hysteresis: Double = 3

    init(id: UUID = UUID(), name: String, mode: PresetMode = .autoRange, sensorID: String? = nil,
         fixedRPM: Int = 2000, minimumTemperature: Double = 45, maximumTemperature: Double = 85,
         minimumRPM: Int = 2000, maximumRPM: Int = 5000, minimums: [Int?] = [2000], hysteresis: Double = 3) {
        self.id = id
        self.name = name
        self.mode = mode
        self.sensorID = sensorID
        self.fixedRPM = fixedRPM
        self.minimumTemperature = minimumTemperature
        self.maximumTemperature = maximumTemperature
        self.minimumRPM = minimumRPM
        self.maximumRPM = maximumRPM
        self.minimums = minimums
        self.hysteresis = hysteresis
    }

    // Tolerant decoding: adding fields never breaks existing presets.json files.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "Профиль"
        mode = (try? c.decodeIfPresent(PresetMode.self, forKey: .mode)) ?? .autoRange
        sensorID = try? c.decodeIfPresent(String.self, forKey: .sensorID)
        fixedRPM = (try? c.decodeIfPresent(Int.self, forKey: .fixedRPM)) ?? 2000
        minimumTemperature = (try? c.decodeIfPresent(Double.self, forKey: .minimumTemperature)) ?? 45
        maximumTemperature = (try? c.decodeIfPresent(Double.self, forKey: .maximumTemperature)) ?? 85
        minimumRPM = (try? c.decodeIfPresent(Int.self, forKey: .minimumRPM)) ?? 2000
        maximumRPM = (try? c.decodeIfPresent(Int.self, forKey: .maximumRPM)) ?? 5000
        minimums = (try? c.decodeIfPresent([Int?].self, forKey: .minimums)) ?? [2000]
        hysteresis = (try? c.decodeIfPresent(Double.self, forKey: .hysteresis)) ?? 3
    }

    var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 80
        && (1...8).contains(minimums.count) && (0...12_000).contains(fixedRPM)
        && (0...120).contains(minimumTemperature) && (0...120).contains(maximumTemperature)
        && minimumTemperature < maximumTemperature
        && (0...12_000).contains(minimumRPM) && (0...12_000).contains(maximumRPM)
        && minimumRPM <= maximumRPM
    }
}
extension Preset {
    /// Why the preset is invalid, in words for the editor; nil when it is fine.
    var problem: String? {
        if valid { return nil }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Введите название профиля" }
        if minimumTemperature >= maximumTemperature { return "«От» должно быть меньше «До» — значение не принято" }
        if minimumRPM > maximumRPM { return "Обороты «от» должны быть не больше «до» — значение не принято" }
        return "Температура 0–120 °C, обороты 0–12 000 — значение не принято"
    }
}

struct PresetStore {
    private struct File: Codable { let version: Int; let presets: [Preset] }
    var url: URL
    static var local: Self { let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/PandaFanControl", isDirectory: true); try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); return Self(url: folder.appendingPathComponent("presets.json")) }
    func load() throws -> [Preset] {
        do {
            let data = try Data(contentsOf: url)
            if let file = try? JSONDecoder().decode(File.self, from: data), file.version == 1 {
                return file.presets.filter(\.valid)
            }
            let legacy = try JSONDecoder().decode(LegacyFile.self, from: data)
            let migrated = legacy.presets.map {
                Preset(id: $0.id, name: $0.name, mode: .autoRange, sensorID: nil,
                       fixedRPM: $0.minimums.compactMap { $0 }.first ?? 2000,
                       minimumTemperature: 45, maximumTemperature: 85,
                       minimumRPM: $0.minimums.compactMap { $0 }.first ?? 2000,
                       maximumRPM: 5000, minimums: $0.minimums)
            }.filter(\.valid)
            try save(migrated)
            return migrated
        } catch let e as CocoaError where e.code == .fileReadNoSuchFile { return [] }
    }

    private struct LegacyFile: Codable { let version: Int; let presets: [LegacyPreset] }
    private struct LegacyPreset: Codable {
        let id: UUID
        let name: String
        let minimums: [Int?]
    }
    func save(_ presets: [Preset]) throws { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; try encoder.encode(File(version: 1, presets: presets)).write(to: url, options: .atomic) }
}
