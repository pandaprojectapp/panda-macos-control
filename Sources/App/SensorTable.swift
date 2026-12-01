import SwiftUI

/// A handful of sensors does not need NSTableView: plain rows avoid a full table relayout every refresh.
struct SensorTable: View {
    let sensors: [Sensor]
    @Binding var order: [KeyPathComparator<Sensor>]

    private var byTemperature: Bool { order.first?.keyPath == \Sensor.temperature }
    private var descending: Bool { order.first?.order == .reverse }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                header("Датчик", active: !byTemperature) { sort(\.name) }
                header("Значение °C", active: byTemperature) { sort(\.temperature) }.frame(width: 150, alignment: .leading)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(sensors.sorted(using: order + [KeyPathComparator(\Sensor.id)]).enumerated()), id: \.element.id) { index, sensor in
                        HStack {
                            Text(sensor.name)
                            Spacer()
                            HStack(spacing: 6) {
                                Circle().fill(Palette.temperature(sensor.temperature)).frame(width: 8, height: 8)
                                Text(String(format: "%.1f", sensor.temperature)).monospacedDigit().fontWeight(.semibold)
                                    .foregroundStyle(Palette.temperature(sensor.temperature))
                            }
                            .frame(width: 150, alignment: .leading)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(index.isMultiple(of: 2) ? Color.primary.opacity(0.04) : .clear)
                    }
                }
            }
        }
    }

    private func header(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).font(.caption.weight(.semibold))
                if active { Image(systemName: descending ? "chevron.down" : "chevron.up").font(.caption2) }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? Color.primary : Color.secondary)
    }

    private func sort<V: Comparable>(_ key: KeyPath<Sensor, V>) {
        // Same column again flips the direction; a new column starts ascending.
        let flip = (order.first?.keyPath == key) && order.first?.order == .forward
        order = [KeyPathComparator(key, order: flip ? .reverse : .forward)]
    }
}
