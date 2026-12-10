import SwiftUI

/// Shared look: system materials and semantic colors adapt to light and dark themes by themselves.
enum Palette {
    static let fans = LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let heat = LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let battery = LinearGradient(colors: [.mint, .green], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let system = LinearGradient(colors: [.purple, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)

    static func temperature(_ t: Double) -> Color {
        t < 50 ? .green : t < 70 ? .yellow : t < 85 ? .orange : .red
    }
}

struct PandaBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let light = scheme == .light
        ZStack {
            // Light theme: a grey canvas so white cards stand out.
            light ? Color(red: 0.90, green: 0.91, blue: 0.93) : Color(nsColor: .windowBackgroundColor)
            RadialGradient(colors: [Color.cyan.opacity(light ? 0.10 : 0.16), .clear], center: .topLeading, startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Color.pink.opacity(light ? 0.08 : 0.12), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 560)
        }
        .ignoresSafeArea()
    }
}

/// Rounded glass card with an icon badge in the header.
struct PandaCard<Content: View>: View {
    let title: String
    let icon: String
    var tint: LinearGradient = Palette.fans
    var stretch = false
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let light = scheme == .light
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 7).fill(tint))
                Text(title).font(.headline)
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: stretch ? .infinity : nil, alignment: .topLeading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            if light { shape.fill(Color.white) } else { shape.fill(.regularMaterial) }
        }
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.black.opacity(light ? 0.12 : 0), lineWidth: 1))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(light ? 0 : 0.08), lineWidth: 1))
        .shadow(color: .black.opacity(light ? 0.10 : 0.25), radius: light ? 6 : 8, y: 2)
    }
}

/// Fan icon that spins in proportion to the real RPM.
/// The rotation is a Core Animation layer animation, so it runs in the render server and costs the app no CPU per frame.
struct SpinningFan: View {
    let rpm: Int?
    var body: some View {
        FanLayer(rpm: rpm)
            .frame(width: 30, height: 30)
            .frame(width: 44, height: 44)
            .background(Circle().fill(Color.cyan.opacity(0.12)))
    }
}

private struct FanLayer: NSViewRepresentable {
    let rpm: Int?
    func makeNSView(context: Context) -> FanLayerView { FanLayerView() }
    func updateNSView(_ view: FanLayerView, context: Context) { view.set(rpm: rpm ?? 0) }
}

final class FanLayerView: NSView {
    private let gradient = CAGradientLayer()
    private let mask = CALayer()
    private var bucket = -1

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        gradient.colors = [NSColor.systemCyan.cgColor, NSColor.systemBlue.cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 1)
        gradient.endPoint = CGPoint(x: 1, y: 0)
        let symbol = NSImage(systemSymbolName: "fan.fill", accessibilityDescription: "Вентилятор")?
            .withSymbolConfiguration(.init(pointSize: 26, weight: .semibold))
        mask.contents = symbol
        mask.contentsGravity = .resizeAspect
        gradient.mask = mask
        layer?.addSublayer(gradient)
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        gradient.frame = bounds
        mask.frame = gradient.bounds
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        mask.contentsScale = window?.backingScaleFactor ?? 2
    }

    func set(rpm: Int) {
        // Restart the animation only when speed changes noticeably, not on every telemetry tick.
        let next = rpm / 300
        guard next != bucket else { return }
        bucket = next
        gradient.removeAnimation(forKey: "spin")
        guard rpm > 0 else { return }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = -2 * Double.pi
        spin.duration = 6000 / Double(max(rpm, 300)) // visual speed, not real
        spin.repeatCount = .infinity
        gradient.add(spin, forKey: "spin")
    }
}

/// Capsule bar showing where a value sits between minimum and maximum.
struct RangeBar: View {
    let value: Double
    let range: ClosedRange<Double>
    var tint: LinearGradient = Palette.fans
    var body: some View {
        GeometryReader { g in
            let span = max(range.upperBound - range.lowerBound, 1)
            let fraction = min(1, max(0, (value - range.lowerBound) / span))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(tint).frame(width: max(8, g.size.width * fraction))
            }
        }
        .frame(height: 8)
    }
}

/// Ring gauge for battery level with a tick at the charge limit.
struct BatteryRing: View {
    let level: Int?
    let limit: Int?
    let charging: Bool
    var limitSubtitle: String? = nil
    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: 14)
            Circle()
                .trim(from: 0, to: Double(level ?? 0) / 100)
                .stroke(Palette.battery, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.8), value: level)
            Capsule().fill(Color.orange).frame(width: 4, height: 20)
                .offset(y: -62).rotationEffect(.degrees(Double(limit ?? 0) * 3.6)).opacity(limit == nil ? 0 : 1)
                .help(limit.map { "Лимит заряда \($0)%" } ?? "Управление зарядкой выключено")
            VStack(spacing: 0) {
                if charging { Image(systemName: "bolt.fill").foregroundStyle(.yellow) }
                Text(level.map { "\($0)%" } ?? "—").font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                Text(limitSubtitle ?? limit.map { "лимит \($0)%" } ?? "лимит выкл.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 124, height: 124)
    }
}

/// Pill-shaped tab bar used in the window header.
struct PillTabs<T: Hashable>: View {
    let items: [(T, String, String)]
    @Binding var selection: T
    @Namespace private var pill
    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.0) { item in
                Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { selection = item.0 } } label: {
                    Label(item.1, systemImage: item.2)
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .foregroundStyle(selection == item.0 ? Color.white : Color.primary)
                        .background {
                            if selection == item.0 { Capsule().fill(Palette.fans).matchedGeometryEffect(id: "pill", in: pill) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.primary.opacity(0.08)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
    }
}

/// Numeric field that commits on Return or when focus leaves: half-typed numbers never reach the profile or disk.
struct NumberField: View {
    let placeholder: String
    let value: Double
    /// Returns whether the value was accepted.
    let commit: (Double) -> Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .focused($focused)
            .onSubmit(apply)
            .onChange(of: focused) { if !$0 { apply() } }
            .onChange(of: value) { text = Self.format($0) } // values only change on commit, never mid-typing
            .onAppear { text = Self.format(value) }
    }

    private func apply() {
        let cleaned = text.replacingOccurrences(of: ",", with: ".").filter { !$0.isWhitespace }
        if let number = Double(cleaned), number.isFinite, commit(number) { text = Self.format(number) }
        else { text = Self.format(value) } // rejected or not a number: back to the stored value
    }

    static func format(_ v: Double) -> String { v.rounded() == v ? String(Int(v)) : String(v) }
}
