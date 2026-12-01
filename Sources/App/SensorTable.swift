import SwiftUI

struct SensorTable: View {
    let sensors: [Sensor]
    @Binding var order: [KeyPathComparator<Sensor>]

    var body: some View {
        Table(sensors.sorted(using: order + [KeyPathComparator(\Sensor.id)]), sortOrder: $order) {
            TableColumn("Датчик", value: \.name)
            TableColumn("Значение °C", value: \.temperature) { sensor in
                HStack(spacing: 6) {
                    Circle().fill(Palette.temperature(sensor.temperature)).frame(width: 8, height: 8)
                    Text(String(format: "%.1f", sensor.temperature)).monospacedDigit().fontWeight(.semibold)
                        .foregroundStyle(Palette.temperature(sensor.temperature))
                }
            }
        }
    }
}
