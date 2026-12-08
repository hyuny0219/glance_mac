import SwiftUI
import CoreLocation

// MARK: - Menu bar label (rendered to a template image)

struct StatusBarLabel: View {
    var style: MenuBarStyle = .detailed
    let metrics: [StatusMetric]
    let snapshot: Snapshot

    var body: some View {
        Group {
            switch style {
            case .icon:
                Image(systemName: "gauge.with.dots.needle.50percent")
                    .font(.system(size: 14, weight: .medium))
            case .compact:
                compact
            case .gauge:
                gauge
            case .detailed:
                detailed
            }
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 1)
        .frame(height: 22)
        .fixedSize()
    }

    // One line per metric: SF Symbol + value (Apple menu-extra style, e.g. "􀧓 11%").
    private var compact: some View {
        HStack(spacing: 2) {
            ForEach(metrics) { metric in
                switch metric {
                case .battery:
                    if snapshot.battery.present { batteryGlyph }
                case .network:
                    HStack(spacing: 3) {
                        Image(systemName: snapshot.network.connectionSymbol)
                        RateText(arrow: "↓", rate: snapshot.network.rxRate)
                    }
                default:
                    HStack(spacing: 3) {
                        Image(systemName: metric.symbol)
                        FixedWidthText(compactValue(metric), widest: widestValues(metric))
                    }
                }
            }
        }
        .font(.system(size: 12, weight: .medium).monospacedDigit())
    }

    // SF Symbol + thin vertical bar for bounded metrics; network and Bluetooth keep their numbers.
    private var gauge: some View {
        HStack(spacing: 5) {
            ForEach(metrics) { metric in
                switch metric {
                case .battery:
                    if snapshot.battery.present { batteryGlyph }
                case .network:
                    HStack(spacing: 3) {
                        Image(systemName: snapshot.network.connectionSymbol)
                        RateText(arrow: "↓", rate: snapshot.network.rxRate)
                    }
                case .bluetooth:
                    HStack(spacing: 3) {
                        Image(systemName: metric.symbol)
                        FixedWidthText(compactValue(metric), widest: widestValues(metric))
                    }
                default:
                    HStack(spacing: 2) {
                        Image(systemName: metric.symbol)
                        VerticalGauge(fraction: gaugeFraction(metric), text: gaugeText(metric),
                                      unit: metric == .temperature ? "°" : "%")
                    }
                }
            }
        }
        .font(.system(size: 12, weight: .medium).monospacedDigit())
    }

    /// 0...1 fill for gauge metrics; nil when there is no reading (drawn as an empty outline).
    private func gaugeFraction(_ metric: StatusMetric) -> Double? {
        switch metric {
        case .cpu: return snapshot.cpu.total
        case .memory: return snapshot.memory.usedFraction
        case .disk: return snapshot.disk.root?.usedFraction
        case .temperature:
            // 30° (idle) … 100° (throttling) mapped to an empty … full bar.
            return snapshot.temperature.available ? (snapshot.temperature.cpuAverage - 30) / 70 : nil
        case .battery, .network, .bluetooth: return nil
        }
    }

    /// Number drawn inside the gauge; `VerticalGauge` adds the (smaller) unit.
    private func gaugeText(_ metric: StatusMetric) -> String {
        if metric == .temperature {
            return snapshot.temperature.available ? String(format: "%.0f", snapshot.temperature.cpuAverage) : "-"
        }
        guard let f = gaugeFraction(metric) else { return "-" }
        return String(format: "%.0f", max(0, min(1, f)) * 100)
    }

    private func compactValue(_ metric: StatusMetric) -> String {
        switch metric {
        case .cpu: return Fmt.percent(snapshot.cpu.total)
        case .memory: return Fmt.percent(snapshot.memory.usedFraction)
        case .disk: return Fmt.percent(snapshot.disk.root?.usedFraction ?? 0)
        case .temperature: return snapshot.temperature.available ? Fmt.temp(snapshot.temperature.cpuAverage) : "-"
        case .bluetooth:
            return !snapshot.bluetooth.available ? "…" : (snapshot.bluetooth.poweredOn ? "\(snapshot.bluetooth.connected.count)" : "off")
        case .battery, .network: return ""
        }
    }

    /// Every widest form `compactValue` can take for a metric; the cell reserves the widest of them.
    private func widestValues(_ metric: StatusMetric) -> [String] {
        switch metric {
        case .cpu, .memory, .disk: return ["100%"]
        case .temperature: return ["100°"]
        case .bluetooth: return ["off", "88", "…"]
        case .battery, .network: return []
        }
    }

    private var batteryGlyph: some View {
        BatteryGlyph(level: Double(snapshot.battery.percent) / 100,
                     text: "\(snapshot.battery.percent)",
                     power: snapshot.battery.powerState,
                     color: .black, bodySize: CGSize(width: 27, height: 13), fixedWidth: true)
    }

    // Two-line caption/value blocks (dense, iStat-like).
    private var detailed: some View {
        HStack(spacing: 5) {
            ForEach(metrics) { metric in
                switch metric {
                case .cpu:
                    block("CPU", metric)
                case .temperature:
                    block("TEMP", metric)
                case .battery:
                    if snapshot.battery.present { batteryGlyph }
                case .memory:
                    block("MEM", metric)
                case .disk:
                    block("SSD", metric)
                case .network:
                    Image(systemName: snapshot.network.connectionSymbol)
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.trailing, -3)
                    VStack(alignment: .trailing, spacing: -1) {
                        RateText(arrow: "↑", rate: snapshot.network.txRate, spacing: 2)
                        RateText(arrow: "↓", rate: snapshot.network.rxRate, spacing: 2)
                    }
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                case .bluetooth:
                    block("BT", metric)
                }
            }
        }
    }

    private func block(_ title: String, _ metric: StatusMetric) -> some View {
        VStack(spacing: -1) {
            Text(title).font(.system(size: 7.5, weight: .medium))
            FixedWidthText(compactValue(metric), widest: widestValues(metric))
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
        }
        .frame(minWidth: 24)
    }
}

/// Vertical level box for the monochrome menu bar: faint outline, translucent fill rising from the
/// bottom, and the value drawn solid on top so it stays readable at any level (like `BatteryGlyph`).
struct VerticalGauge: View {
    let fraction: Double?
    let text: String
    var unit = ""
    var size = CGSize(width: 25, height: 17)

    var body: some View {
        let inset: CGFloat = 1.5
        let level = CGFloat(min(1, max(0, fraction ?? 0)))
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(.black.opacity(0.45), lineWidth: 1)
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(.black.opacity(0.32))
                .frame(height: (size.height - inset * 2) * level)
                .padding(inset)
            // The unit is set smaller so "100%" still fits the box.
            (Text(text) + Text(text == "-" ? "" : unit).font(.system(size: 7, weight: .bold, design: .rounded)))
                .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: size.width, height: size.height)
    }
}

/// Arrow pinned on the left, rate right-aligned in a fixed-width slot, so neither moves as the value changes.
struct RateText: View {
    let arrow: String
    let rate: Double
    var spacing: CGFloat = 1

    var body: some View {
        HStack(spacing: spacing) {
            Text(arrow)
            FixedWidthText(Fmt.compactRate(rate), widest: Fmt.widestCompactRate)
        }
    }
}

/// Text whose width is always that of `widest`, so a changing value never shifts its neighbours.
struct FixedWidthText: View {
    let text: String
    let widest: [String]
    var alignment: Alignment = .trailing

    init(_ text: String, widest: String, alignment: Alignment = .trailing) {
        self.init(text, widest: [widest], alignment: alignment)
    }

    init(_ text: String, widest: [String], alignment: Alignment = .trailing) {
        self.text = text
        self.widest = widest
        self.alignment = alignment
    }

    var body: some View {
        ZStack {
            let samples = widest + [text]  // the live value too, so an unexpected longer one is never clipped
            ForEach(samples.indices, id: \.self) { Text(samples[$0]) }
        }
        .hidden()
        .overlay(alignment: alignment) { Text(text).lineLimit(1).fixedSize() }
    }
}

/// Battery outline with a translucent fill to `level` and the number drawn solid on top,
/// so it stays readable at any level and in monochrome template images.
struct BatteryGlyph: View {
    let level: Double
    let text: String
    let power: PowerState
    let color: Color
    let bodySize: CGSize
    /// Keep the power-symbol slot even on battery, so the glyph's width never changes (menu bar).
    var fixedWidth = false

    var body: some View {
        let h = bodySize.height
        let radius = h * 0.3
        let inset = max(1.5, h * 0.12)
        HStack(spacing: 1) {
            if fixedWidth {
                ZStack {
                    Image(systemName: "bolt.fill")
                    Image(systemName: "powerplug.fill")
                }
                .hidden()
                .overlay(alignment: .trailing) {
                    if let symbol = powerSymbol { Image(systemName: symbol).foregroundStyle(color) }
                }
                .font(.system(size: h * 0.62, weight: .bold))
            } else if let symbol = powerSymbol {
                Image(systemName: symbol)
                    .font(.system(size: h * 0.62, weight: .bold))
                    .foregroundStyle(color)
            }
            HStack(spacing: h * 0.06) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(color.opacity(0.45), lineWidth: max(1, h * 0.08))
                    let fillW = max(0, (bodySize.width - inset * 2) * CGFloat(min(1, max(0, level))))
                    ZStack {
                        RoundedRectangle(cornerRadius: max(1, radius - inset * 0.6), style: .continuous)
                            .fill(color.opacity(0.32))
                            .frame(width: fillW)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(text)
                            .font(.system(size: h * 0.68, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(color)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .padding(inset)
                }
                .frame(width: bodySize.width, height: h)
                RoundedRectangle(cornerRadius: h * 0.08)
                    .fill(color.opacity(0.45))
                    .frame(width: max(1.5, h * 0.11), height: h * 0.36)
            }
        }
        .fixedSize()
    }

    private var powerSymbol: String? {
        switch power {
        case .battery: return nil
        case .charging: return "bolt.fill"
        case .pluggedIn: return "powerplug.fill"
        }
    }
}

// MARK: - Detail page components

/// Headline of a detail page: caption on the left, the big number on the right.
struct DetailHeader: View {
    let title: String          // shown in the page header; kept for call-site clarity
    let value: String
    var caption: String? = nil
    var symbol: String? = nil
    var symbolActive = true

    var body: some View {
        HStack(alignment: .lastTextBaseline) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(symbolActive ? Theme.accent : Color.secondary)
                }
                if let caption {
                    Text(caption).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Text(value)
                .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

struct StatRow: View {
    let label: String
    let value: String
    var dot: Color? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).monospacedDigit().lineLimit(1)
        }
        .font(.system(size: 12))
    }
}

struct LegendItem: View {
    let label: String
    let color: Color
    var body: some View {
        HStack(spacing: 4) {
            Capsule().fill(color).frame(width: 10, height: 3)
            Text(label).foregroundStyle(.secondary)
        }
        .font(.system(size: 10.5))
    }
}

struct SubHeading: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 4)
    }
}

struct UsageBar: View {
    var segments: [(Double, Color)]
    var height: CGFloat = 6

    init(_ value: Double, color: Color, height: CGFloat = 6) {
        segments = [(value, color)]
        self.height = height
    }

    init(segments: [(Double, Color)], height: CGFloat = 6) {
        self.segments = segments
        self.height = height
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                HStack(spacing: 0) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                        Rectangle().fill(seg.1)
                            .frame(width: geo.size.width * CGFloat(max(0, min(1, seg.0))))
                    }
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: height)
    }
}

struct Sparkline: View {
    var values: [Double]
    var maxValue: Double? = nil
    var minValue: Double = 0
    var color: Color
    var capacity = 60
    var filled = true

    var body: some View {
        GeometryReader { geo in
            let mx = max(maxValue ?? (values.max() ?? 0), minValue + 1e-9)
            let w = geo.size.width, h = geo.size.height
            let step = w / CGFloat(max(capacity - 1, 1))
            let startX = w - step * CGFloat(max(values.count - 1, 0))
            let points = values.enumerated().map { i, v in
                CGPoint(x: startX + CGFloat(i) * step,
                        y: h - h * CGFloat(min(max((v - minValue) / (mx - minValue), 0), 1)))
            }
            ZStack {
                if points.count > 1 {
                    if filled {
                        Path { p in
                            p.move(to: CGPoint(x: points[0].x, y: h))
                            points.forEach { p.addLine(to: $0) }
                            p.addLine(to: CGPoint(x: points.last!.x, y: h))
                            p.closeSubpath()
                        }
                        .fill(LinearGradient(colors: [color.opacity(0.28), color.opacity(0.02)],
                                             startPoint: .top, endPoint: .bottom))
                    }
                    Path { p in
                        p.move(to: points[0])
                        points.dropFirst().forEach { p.addLine(to: $0) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}

struct ChartBox<Content: View>: View {
    var height: CGFloat = 48
    @ViewBuilder var content: Content
    var body: some View {
        content
            .frame(height: height)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.035)))
    }
}

// MARK: CPU

struct CPUDetail: View {
    @EnvironmentObject private var m: ResourceMonitor

    var body: some View {
        let c = m.snapshot.cpu
        DetailHeader(title: "CPU", value: Fmt.percent(c.total), caption: "\(c.perCore.count)코어")
        ChartBox { Sparkline(values: m.cpuHistory, maxValue: 1, color: Theme.usage(c.total)) }
        HStack(spacing: 16) {
            StatRow(label: "사용자", value: Fmt.percent(c.user), dot: Theme.accent)
            StatRow(label: "시스템", value: Fmt.percent(c.system), dot: Theme.accent.opacity(0.45))
        }
        if !c.perCore.isEmpty {
            SubHeading(text: "코어별")
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(c.perCore.enumerated()), id: \.offset) { _, v in
                    GeometryReader { geo in
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 2).fill(Theme.track)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Theme.usage(v))
                                .frame(height: max(2, geo.size.height * CGFloat(v)))
                        }
                    }
                }
            }
            .frame(height: 24)
        }
    }
}

// MARK: Memory

struct MemoryDetail: View {
    @EnvironmentObject private var m: ResourceMonitor

    var body: some View {
        let mem = m.snapshot.memory
        let total = Double(max(mem.total, 1))
        DetailHeader(title: "메모리", value: Fmt.percent(mem.usedFraction),
                     caption: "\(Fmt.bytes(mem.used, base: 1024)) / \(Fmt.bytes(mem.total, base: 1024)) 사용")
        UsageBar(segments: [
            (Double(mem.app) / total, Theme.accent),
            (Double(mem.wired) / total, Theme.accent.opacity(0.6)),
            (Double(mem.compressed) / total, Theme.accent.opacity(0.32)),
        ], height: 8)
        VStack(spacing: 5) {
            StatRow(label: "앱 메모리", value: Fmt.bytes(mem.app, base: 1024), dot: Theme.accent)
            StatRow(label: "와이어드", value: Fmt.bytes(mem.wired, base: 1024), dot: Theme.accent.opacity(0.6))
            StatRow(label: "압축됨", value: Fmt.bytes(mem.compressed, base: 1024), dot: Theme.accent.opacity(0.32))
        }
        Divider()
        VStack(spacing: 5) {
            HStack {
                Text("메모리 압력").foregroundStyle(.secondary)
                Spacer()
                PressurePill(level: mem.pressureLevel)
            }
            .font(.system(size: 11.5))
            StatRow(label: "스왑 사용", value: Fmt.bytes(mem.swapUsed, base: 1024))
            StatRow(label: "캐시된 파일", value: Fmt.bytes(mem.cached, base: 1024))
        }
    }
}

struct PressurePill: View {
    let level: Int
    var body: some View {
        let (text, color): (String, Color) = {
            switch level {
            case 4: return ("위험", .red)
            case 2: return ("경고", .orange)
            default: return ("정상", .green)
            }
        }()
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.13)))
    }
}

// MARK: Disk

struct DiskDetail: View {
    @EnvironmentObject private var m: ResourceMonitor

    var body: some View {
        let d = m.snapshot.disk
        let root = d.root
        DetailHeader(title: "디스크", value: Fmt.percent(root?.usedFraction ?? 0),
                     caption: root.map { "\(Fmt.bytes($0.available)) 사용 가능" })
        ForEach(d.volumes) { v in
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: v.isRoot ? "internaldrive" : "externaldrive")
                        .foregroundStyle(.secondary)
                    Text(v.name).lineLimit(1)
                    Spacer()
                    Text("\(Fmt.bytes(v.used)) / \(Fmt.bytes(v.total))")
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.system(size: 11.5))
                UsageBar(v.usedFraction, color: Theme.usage(v.usedFraction))
            }
        }
        Divider()
        HStack(spacing: 16) {
            StatRow(label: "읽기", value: Fmt.rate(d.readRate))
            StatRow(label: "쓰기", value: Fmt.rate(d.writeRate))
        }
    }
}

// MARK: Network

/// RM_PRIVACY=1 hides SSIDs and IP addresses (for public screenshots).
enum Privacy {
    static let on = ProcessInfo.processInfo.environment["RM_PRIVACY"] != nil
    static func ip(_ ip: String) -> String { on ? "비공개" : ip }
}

struct NetworkDetail: View {
    @EnvironmentObject private var m: ResourceMonitor

    var body: some View {
        let n = m.snapshot.network
        let peak = max(m.rxHistory.max() ?? 0, m.txHistory.max() ?? 0, 1024)
        DetailHeader(title: "네트워크", value: "↓ " + Fmt.rate(n.rxRate),
                     caption: "\(n.connectionName) · ↑ \(Fmt.rate(n.txRate))",
                     symbol: n.connectionSymbol, symbolActive: n.primaryKind != nil)
        ChartBox {
            ZStack {
                Sparkline(values: m.rxHistory, maxValue: peak, color: Theme.accent)
                Sparkline(values: m.txHistory, maxValue: peak, color: .orange, filled: false)
            }
        }
        HStack(spacing: 12) {
            LegendItem(label: "다운로드", color: Theme.accent)
            LegendItem(label: "업로드", color: .orange)
            Spacer()
            Text("최대 " + Fmt.rate(peak)).font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
        ForEach(n.interfaces) { iface in
            Divider()
            if iface.kind == .wifi {
                WiFiBlock(iface: iface, wifi: n.wifi)
            } else {
                EthernetBlock(iface: iface)
            }
        }
        if !n.interfaces.contains(where: { $0.kind == .ethernet }) {
            Divider()
            InterfaceTitle(symbol: "cable.connector", name: "Ethernet", detail: nil, status: "연결 안 됨", active: false)
        }
    }
}

struct InterfaceTitle: View {
    let symbol: String
    let name: String
    let detail: String?
    let status: String
    let active: Bool
    var variableValue: Double? = nil

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol, variableValue: variableValue)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? Theme.accent : .secondary)
                .frame(width: 16)
            Text(name).font(.system(size: 12, weight: .semibold))
            if let detail {
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(status).font(.system(size: 11)).foregroundStyle(active ? .green : .secondary)
        }
    }
}

struct WiFiBlock: View {
    @EnvironmentObject private var m: ResourceMonitor
    let iface: NetInterface
    let wifi: WiFiInfo?

    var body: some View {
        let connected = wifi?.isConnected == true
        let powerOn = wifi?.powerOn == true
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                InterfaceTitle(symbol: powerOn ? "wifi" : "wifi.slash", name: "Wi-Fi",
                               detail: connected ? (Privacy.on ? "내 네트워크" : (wifi?.ssid ?? "이름 숨김")) : nil,
                               status: statusText, active: connected, variableValue: wifi?.quality ?? 0)
                if wifi != nil {
                    Toggle("", isOn: Binding(get: { powerOn }, set: { m.setWiFiPower($0) }))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                        .disabled(m.wifiScan.powerBusy)
                        .help(powerOn ? "Wi-Fi 끄기" : "Wi-Fi 켜기")
                }
            }
            if let w = wifi, connected {
                VStack(spacing: 4) {
                    StatRow(label: "신호", value: "\(w.qualityText) · \(w.rssi) dBm")
                    StatRow(label: "채널", value: [w.band, w.channel.map { "ch \($0)" }, w.phyMode]
                        .compactMap { $0 }.joined(separator: " · "))
                    StatRow(label: "링크 속도", value: String(format: "%.0f Mbps", w.txRate))
                    if let ip = iface.ipv4.first { StatRow(label: "IP 주소", value: Privacy.ip(ip)) }
                }
                .padding(.leading, 23)
                if w.ssid == nil && !m.wifiScan.namesHidden { locationButton }
            }
            if let err = m.wifiScan.error {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 23)
            }
            if powerOn {
                WiFiNetworkList(currentSSID: wifi?.ssid)
                    .padding(.leading, 23)
            }
        }
    }

    private var locationButton: some View {
        Button {
            m.requestLocation()
        } label: {
            Text(m.locationStatus == .notDetermined ? "네트워크 이름 보기…" : "위치 서비스 설정 열기…")
                .font(.system(size: 11))
        }
        .buttonStyle(.link)
        .padding(.leading, 23)
        .help("macOS는 위치 권한이 있어야 Wi-Fi 이름을 알려줍니다")
    }

    private var statusText: String {
        guard let w = wifi else { return "없음" }
        if m.wifiScan.powerBusy { return w.powerOn ? "끄는 중…" : "켜는 중…" }
        if !w.powerOn { return "꺼짐" }
        return w.isConnected ? "연결됨" : "연결 안 됨"
    }
}

/// Nearby networks; click one to join (inline password field for new secured networks).
struct WiFiNetworkList: View {
    @EnvironmentObject private var m: ResourceMonitor
    let currentSSID: String?
    @FocusState private var passwordFocused: Bool

    var body: some View {
        let s = m.wifiScan
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                SubHeading(text: "네트워크")
                Spacer()
                if s.scanning {
                    ProgressView().controlSize(.mini).padding(.top, 4)
                } else {
                    Button { m.scanWiFi() } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 10.5, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                    .help("다시 검색")
                }
            }
            if s.namesHidden {
                Text("위치 권한이 있어야 주변 네트워크 이름을 볼 수 있어요")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Button { m.requestLocation() } label: {
                    Text(m.locationStatus == .notDetermined ? "권한 요청…" : "위치 서비스 설정 열기…")
                        .font(.system(size: 11))
                }
                .buttonStyle(.link)
            } else if sorted.isEmpty {
                Text(s.scanning || s.lastScan == nil ? "검색 중…" : "주변에 네트워크가 없어요")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .padding(.vertical, 3)
            }
            ForEach(Array(sorted.enumerated()), id: \.element.id) { i, net in
                row(net, index: i)
                if s.passwordFor == net.ssid { passwordField(net) }
            }
        }
        .onAppear { m.scanWiFiIfStale() }
        .onDisappear { m.wifiScan.passwordFor = nil; m.wifiScan.password = "" }
    }

    /// Current network first, then saved ones, then by signal.
    private var sorted: [WiFiNetwork] {
        m.wifiScan.networks.sorted {
            let a = ($0.ssid == currentSSID ? 0 : 1, $0.known ? 0 : 1, -$0.rssi)
            let b = ($1.ssid == currentSSID ? 0 : 1, $1.known ? 0 : 1, -$1.rssi)
            return a < b
        }
    }

    private func row(_ net: WiFiNetwork, index: Int) -> some View {
        let current = net.ssid == currentSSID
        let joining = m.wifiScan.joining == net.ssid
        let hoverID = "wifi:" + net.ssid
        return Button {
            select(net)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "wifi", variableValue: net.quality)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(current ? Theme.accent : .primary)
                    .frame(width: 16)
                Text(displayName(net, index: index)).lineLimit(1).truncationMode(.middle)
                    .fontWeight(current ? .semibold : .regular)
                if net.known && !current {
                    Text("저장됨").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if let band = net.band {
                    Text(band).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                if net.secure {
                    Image(systemName: "lock.fill").font(.system(size: 9.5)).foregroundStyle(.secondary)
                }
                if joining {
                    ProgressView().controlSize(.mini)
                } else if current {
                    Image(systemName: "checkmark").font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .font(.system(size: 11.5))
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(m.hovered == hoverID && !current ? Theme.moduleHover : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -5)
        .disabled(m.wifiScan.joining != nil && !joining)
        .onHover { inside in
            if inside { m.hovered = hoverID } else if m.hovered == hoverID { m.hovered = nil }
        }
    }

    private func displayName(_ net: WiFiNetwork, index: Int) -> String {
        guard Privacy.on else { return net.ssid }
        if net.ssid == currentSSID { return "내 네트워크" }
        return "네트워크 \(sorted.contains { $0.ssid == currentSSID } ? index : index + 1)"
    }

    private func passwordField(_ net: WiFiNetwork) -> some View {
        HStack(spacing: 6) {
            SecureField("암호", text: $m.wifiScan.password)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .focused($passwordFocused)
                .onSubmit { connect(net) }
            Button("연결") { connect(net) }
                .controlSize(.small)
                .disabled(m.wifiScan.password.isEmpty || m.wifiScan.joining != nil)
        }
        .padding(.leading, 23)
        .padding(.vertical, 3)
        .onAppear { passwordFocused = true }
    }

    private func select(_ net: WiFiNetwork) {
        let m = m
        guard net.ssid != currentSSID, m.wifiScan.joining == nil else { return }
        if net.secure && !net.known {
            // New secured network: ask for the password first.
            m.wifiScan.password = ""
            m.wifiScan.passwordFor = m.wifiScan.passwordFor == net.ssid ? nil : net.ssid
            return
        }
        m.wifiScan.passwordFor = nil
        m.joinWiFi(net.ssid, password: nil) { ok in
            // Saved password missing/rejected → ask for it.
            if !ok && net.secure { m.wifiScan.password = ""; m.wifiScan.passwordFor = net.ssid }
        }
    }

    private func connect(_ net: WiFiNetwork) {
        let m = m
        let pw = m.wifiScan.password
        guard !pw.isEmpty else { return }
        m.joinWiFi(net.ssid, password: pw) { ok in
            if ok { m.wifiScan.passwordFor = nil; m.wifiScan.password = "" }
        }
    }
}

struct EthernetBlock: View {
    let iface: NetInterface

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            InterfaceTitle(symbol: "cable.connector", name: iface.displayName, detail: nil,
                           status: "연결됨", active: true)
            VStack(spacing: 4) {
                StatRow(label: "링크 속도", value: Fmt.linkSpeed(iface.linkSpeed))
                if let ip = iface.ipv4.first { StatRow(label: "IP 주소", value: Privacy.ip(ip)) }
                StatRow(label: "속도", value: "↓ \(Fmt.rate(iface.rxRate))  ↑ \(Fmt.rate(iface.txRate))")
            }
            .padding(.leading, 23)
        }
    }
}

// MARK: Temperature

struct TemperatureDetail: View {
    @EnvironmentObject private var m: ResourceMonitor

    var body: some View {
        let t = m.snapshot.temperature
        DetailHeader(title: "온도", value: String(format: "%.0f°C", t.cpuAverage), caption: "CPU · SoC 다이 평균")
        ChartBox {
            Sparkline(values: m.tempHistory, maxValue: 100, minValue: 20, color: Theme.temperature(t.cpuAverage))
        }
        VStack(spacing: 5) {
            StatRow(label: "CPU 최고", value: String(format: "%.0f°C", t.cpuMax))
            if let ssd = t.ssd { StatRow(label: "SSD", value: String(format: "%.0f°C", ssd)) }
            if let b = t.battery { StatRow(label: "배터리", value: String(format: "%.0f°C", b)) }
        }
    }
}

// MARK: Battery

struct BatteryDetail: View {
    @EnvironmentObject private var m: ResourceMonitor

    var body: some View {
        let b = m.snapshot.battery
        let low = b.percent <= 20 && !b.onAC
        DetailHeader(title: "배터리", value: "\(b.percent)%", caption: stateText(b))
        UsageBar(Double(b.percent) / 100, color: low ? .red : (b.isCharging ? .green : Theme.accent), height: 8)
        VStack(spacing: 5) {
            if let w = b.watts, w != 0 {
                StatRow(label: w > 0 ? "충전 전력" : "소비 전력", value: String(format: "%.1f W", abs(w)))
            }
            if let h = b.health { StatRow(label: "최대 용량", value: Fmt.percent(h)) }
            if let c = b.cycleCount { StatRow(label: "충전 사이클", value: "\(c)회") }
            if let t = b.temperature { StatRow(label: "온도", value: String(format: "%.0f°C", t)) }
            if b.onAC, let aw = b.adapterWatts { StatRow(label: "전원 어댑터", value: "\(aw)W") }
        }
    }

    private func stateText(_ b: BatteryStats) -> String {
        if b.isCharging {
            return "충전 중" + (b.timeToFull.map { " · 완충까지 \(Fmt.minutes($0))" } ?? "")
        }
        if b.onAC { return b.isCharged || b.percent >= 100 ? "완충됨 · 전원 연결됨" : "전원 연결됨 · 충전 대기" }
        return "배터리 사용 중" + (b.timeToEmpty.map { " · \(Fmt.minutes($0)) 남음" } ?? "")
    }
}

// MARK: Bluetooth

struct BluetoothDetail: View {
    @EnvironmentObject private var m: ResourceMonitor

    var body: some View {
        let bt = m.snapshot.bluetooth
        DetailHeader(title: "블루투스",
                     value: !bt.available ? "…" : (bt.poweredOn ? "\(bt.connected.count)대" : "끔"),
                     caption: !bt.available ? "확인 중…" : (bt.poweredOn ? "연결된 기기" : "블루투스가 꺼져 있어요"))
        if bt.poweredOn {
            if bt.connected.isEmpty {
                Text("연결된 기기가 없어요").font(.system(size: 11.5)).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 7) { ForEach(bt.connected) { DeviceRow(device: $0) } }
            }
            if let err = m.btConnect.error {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !bt.paired.isEmpty {
                SubHeading(text: "연결 가능한 기기")
                VStack(spacing: 0) { ForEach(bt.paired) { ConnectableDeviceRow(device: $0) } }
            }
            NearbyDevicesSection()
        }
    }
}

/// Unpaired devices found by an inquiry (runs while the Bluetooth page is open); click to pair.
struct NearbyDevicesSection: View {
    @EnvironmentObject private var m: ResourceMonitor
    @FocusState private var pinFocused: Bool

    var body: some View {
        let s = m.btPair
        let paired = Set(m.snapshot.bluetooth.paired.map(\.address) + m.snapshot.bluetooth.connected.map(\.address))
        let found = s.found.filter { !paired.contains($0.address) }
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                SubHeading(text: "새 기기")
                Spacer()
                if s.scanning {
                    ProgressView().controlSize(.mini).padding(.top, 4)
                }
            }
            if let err = s.error {
                Text(err).font(.system(size: 11)).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if found.isEmpty {
                Text("검색 중… 연결할 기기를 페어링 모드로 두세요")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 3)
            }
            ForEach(found) { dev in
                row(dev)
                if s.pairing == dev.address, let prompt = s.prompt { promptView(prompt) }
            }
        }
        .onAppear { m.pairing.startScan() }
        .onDisappear { m.pairing.stopScan() }
    }

    private func row(_ dev: BTNearby) -> some View {
        let pairing = m.btPair.pairing == dev.address
        let hoverID = "bt-new:" + dev.address
        return Button {
            if !pairing { m.pairing.startPairing(dev.address) }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: dev.symbol)
                    .font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 16)
                Text(dev.displayName).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(dev.name == nil ? .secondary : .primary)
                Spacer(minLength: 4)
                if pairing {
                    Text("페어링 중…").font(.system(size: 10)).foregroundStyle(.secondary)
                    ProgressView().controlSize(.mini)
                } else if m.hovered == hoverID {
                    Text("페어링").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.accent)
                }
            }
            .font(.system(size: 11.5))
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(m.hovered == hoverID ? Theme.moduleHover : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -5)
        .disabled(m.btPair.pairing != nil && !pairing)
        .help(dev.name == nil ? "이름을 알 수 없는 기기 (\(dev.address))" : "‘\(dev.displayName)’와 페어링")
        .onHover { inside in
            if inside { m.hovered = hoverID } else if m.hovered == hoverID { m.hovered = nil }
        }
    }

    @ViewBuilder private func promptView(_ prompt: BTPairState.Prompt) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            switch prompt {
            case .pin:
                Text("기기의 PIN을 입력하세요 (모르면 보통 0000)").font(.system(size: 11)).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    TextField("PIN", text: $m.btPair.pin)
                        .textFieldStyle(.roundedBorder).controlSize(.small)
                        .focused($pinFocused)
                        .onSubmit { m.pairing.submitPIN() }
                    Button("확인") { m.pairing.submitPIN() }.controlSize(.small)
                        .disabled(m.btPair.pin.isEmpty)
                }
                .onAppear { pinFocused = true }
            case .confirm(let n):
                Text("기기에 표시된 번호가 맞나요?").font(.system(size: 11)).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Text(String(format: "%06u", n)).font(.system(size: 16, weight: .semibold, design: .monospaced))
                    Spacer()
                    Button("취소") { m.pairing.confirm(false) }.controlSize(.small)
                    Button("맞아요") { m.pairing.confirm(true) }.controlSize(.small).keyboardShortcut(.defaultAction)
                }
            case .passkey(let n):
                Text("기기에서 이 번호를 입력하고 Return을 누르세요").font(.system(size: 11)).foregroundStyle(.secondary)
                HStack {
                    Text(String(format: "%06u", n)).font(.system(size: 16, weight: .semibold, design: .monospaced))
                    Spacer()
                    Button("취소") { m.pairing.cancelPairing() }.controlSize(.small)
                }
            }
        }
        .padding(.leading, 23)
        .padding(.vertical, 3)
    }
}

/// A paired, not-connected device; click to connect.
struct ConnectableDeviceRow: View {
    @EnvironmentObject private var m: ResourceMonitor
    let device: BTDevice

    var body: some View {
        let connecting = m.btConnect.connecting == device.address
        let hoverID = "bt:" + device.address
        Button {
            m.connectBluetooth(device)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: device.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(device.name).lineLimit(1)
                Spacer(minLength: 4)
                if connecting {
                    Text("연결 중…").font(.system(size: 10)).foregroundStyle(.secondary)
                    ProgressView().controlSize(.mini)
                } else if m.hovered == hoverID {
                    Text("연결").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.accent)
                }
            }
            .font(.system(size: 11.5))
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(m.hovered == hoverID ? Theme.moduleHover : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -5)
        .disabled(m.btConnect.connecting != nil && !connecting)
        .help("‘\(device.name)’에 연결")
        .onHover { inside in
            if inside { m.hovered = hoverID } else if m.hovered == hoverID { m.hovered = nil }
        }
    }
}

struct DeviceRow: View {
    let device: BTDevice

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: device.symbol)
                .font(.system(size: 12))
                .foregroundStyle(device.connected ? Theme.accent : .secondary)
                .frame(width: 16)
            Text(device.name).lineLimit(1)
                .foregroundStyle(device.connected ? .primary : .secondary)
            Spacer()
            ForEach(device.batteries, id: \.label) { b in
                HStack(spacing: 2) {
                    if b.label != "배터리" { Text(b.label).foregroundStyle(.secondary) }
                    Text("\(b.percent)%")
                        .monospacedDigit()
                        .foregroundStyle(b.percent <= 20 ? .red : .primary)
                }
            }
        }
        .font(.system(size: 11.5))
    }
}
