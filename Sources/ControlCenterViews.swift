import AppKit
import SwiftUI

// MARK: - Home: Control Center section

/// Top of the home page, laid out like macOS Control Center.
struct ControlCenterSection: View {
    @EnvironmentObject private var m: ResourceMonitor

    var body: some View {
        let c = m.controls
        HStack(alignment: .top, spacing: Theme.moduleSpacing) {
            ConnectivityModule()
            VStack(spacing: Theme.moduleSpacing) {
                HStack(spacing: Theme.moduleSpacing) {
                    SquareToggle(id: "dark", symbol: "circle.lefthalf.filled", title: "다크 모드", on: c.dark,
                                 help: c.dark ? "다크 모드 끄기" : "다크 모드 켜기") { m.toggleDarkMode() }
                        .disabled(!c.canSetDark)
                    SquareToggle(id: "mirror", symbol: "rectangle.on.rectangle", title: "화면 미러링", on: c.mirrored,
                                 help: "화면 미러링 (AirPlay 기기 선택)") { m.openScreenMirroring() }
                }
                HStack(spacing: Theme.moduleSpacing) {
                    SquareToggle(id: "awake", symbol: "cup.and.saucer.fill", title: "잠자기 방지", on: c.keepAwake,
                                 help: c.keepAwake ? "잠자기 방지 끄기" : "잠자기 방지 (화면이 꺼지지 않게)") { m.toggleKeepAwake() }
                    SquareToggle(id: "lid", symbol: "laptopcomputer", title: "클램쉘", on: c.lidAwake == true,
                                 busy: c.lidBusy,
                                 help: (c.lidAwake == true
                                    ? "덮개를 닫아도 깨어 있음 · 눌러서 끄기\n가방에 넣기 전에 꼭 끄세요"
                                    : "덮개를 닫아도 잠자지 않게 하기")
                                    + (c.lidRule ? " (Touch ID)" : "\n처음 한 번은 관리자 암호로 Touch ID용 설정을 설치합니다")) { m.toggleLidAwake() }
                        .disabled(c.lidAwake == nil)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)

        if let err = c.error {
            Text(err).font(.system(size: 11)).foregroundStyle(.red)
        }
        if let b = c.brightness {
            SliderModule(id: "display", title: "디스플레이", value: Double(b),
                         symbol: "sun.max.fill", page: .display) { m.setBrightness(Float($0)) }
        }
        if let v = c.volume {
            SliderModule(id: "sound", title: "사운드", value: c.muted ? 0 : Double(v),
                         symbol: volumeSymbol(c.muted ? 0 : v), page: .sound) { m.setVolume(Float($0)) }
        }
        NowPlayingModule()
    }
}

func volumeSymbol(_ v: Float) -> String {
    switch v {
    case ..<0.001: return "speaker.slash.fill"
    case ..<0.34: return "speaker.wave.1.fill"
    case ..<0.67: return "speaker.wave.2.fill"
    default: return "speaker.wave.3.fill"
    }
}

/// Platter background shared by the control modules.
struct Platter<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.moduleRadius, style: .continuous).fill(Theme.moduleFill))
    }
}

/// Round Control Center toggle: accent when on.
struct CircleToggle: View {
    @EnvironmentObject private var m: ResourceMonitor
    let id: String
    let symbol: String
    let on: Bool
    var busy = false
    var help: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(on ? Theme.accent : (m.hovered == id ? Theme.moduleHover : Theme.track))
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(on ? Color.white : Color.primary)
                    .opacity(busy ? 0.4 : 1)
            }
            .frame(width: 28, height: 28)
            .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(busy)
        .help(help)
        .onHover { inside in
            if inside { m.hovered = id } else if m.hovered == id { m.hovered = nil }
        }
    }
}

/// Wi-Fi, Bluetooth, AirDrop as separate tiles. The circle toggles; the rest opens the detail.
struct ConnectivityModule: View {
    @EnvironmentObject private var m: ResourceMonitor

    var body: some View {
        let wifi = m.snapshot.network.wifi
        let bt = m.snapshot.bluetooth
        let btOn = m.controls.btPower ?? bt.poweredOn
        let airdropOn = m.controls.airdropMode.map { $0 != "Off" } ?? false
        VStack(spacing: Theme.moduleSpacing) {
            if let w = wifi {
                ConnectivityTile(id: "cc-wifi", symbol: "wifi", title: "Wi-Fi", status: wifiStatus(w),
                                 on: w.powerOn, busy: m.wifiScan.powerBusy,
                                 toggle: { m.toggleWiFi() }, open: { m.page = .network })
            }
            ConnectivityTile(id: "cc-bt", symbol: "dot.radiowaves.left.and.right", title: "블루투스",
                             status: m.controls.btPowerBusy ? (btOn ? "켜는 중…" : "끄는 중…")
                                 : (!btOn ? "끔" : (bt.connected.isEmpty ? "켬" : "\(bt.connected.count)대 연결됨")),
                             on: btOn, busy: m.controls.btPowerBusy,
                             toggle: { m.toggleBluetoothPower() }, open: { m.page = .bluetooth })
            ConnectivityTile(id: "cc-airdrop", symbol: "dot.radiowaves.up.forward", title: "AirDrop",
                             status: AirDrop.modeText, on: airdropOn, busy: false,
                             toggle: { AirDrop.openWindow(); m.actions.close() },
                             open: { AirDrop.openWindow(); m.actions.close() })
        }
    }

    private func wifiStatus(_ w: WiFiInfo) -> String {
        if m.wifiScan.powerBusy { return w.powerOn ? "끄는 중…" : "켜는 중…" }
        if !w.powerOn { return "끔" }
        guard w.isConnected else { return "연결 안 됨" }
        if Privacy.on { return "내 네트워크" }
        return w.ssid ?? "연결됨"
    }
}

/// One connectivity tile: round toggle on the left, title/status opening the detail page.
struct ConnectivityTile: View {
    @EnvironmentObject private var m: ResourceMonitor
    let id: String
    let symbol: String
    let title: String
    let status: String
    let on: Bool
    let busy: Bool
    let toggle: () -> Void
    let open: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            CircleToggle(id: id + "-toggle", symbol: symbol, on: on, busy: busy,
                         help: on ? "\(title) 끄기" : "\(title) 켜기", action: toggle)
            Button {
                m.hovered = nil
                open()
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(status).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { inside in
                if inside { m.hovered = id } else if m.hovered == id { m.hovered = nil }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.moduleRadius, style: .continuous)
                .fill(m.hovered == id ? Theme.moduleHover : Theme.moduleFill)
        )
    }
}

/// Small wide tile: round toggle + title/subtitle; the whole tile toggles.
struct ToggleTile: View {
    @EnvironmentObject private var m: ResourceMonitor
    let id: String
    let symbol: String
    let title: String
    let subtitle: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(on ? Theme.accent : Theme.track)
                    Image(systemName: symbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(on ? Color.white : Color.primary)
                }
                .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(subtitle).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.moduleRadius, style: .continuous)
                    .fill(m.hovered == id ? Theme.moduleHover : Theme.moduleFill)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.moduleRadius, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .onHover { inside in
            if inside { m.hovered = id } else if m.hovered == id { m.hovered = nil }
        }
    }
}

/// Control Center slider: thick track, white fill ending in a round knob, symbol inside.
struct CCSlider: View {
    let value: Double
    var symbol: String? = nil
    let onChange: (Double) -> Void
    private let height: CGFloat = 22

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let v = min(1, max(0, value))
            let knobX = (w - height) * v
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(Color.white)
                    .frame(width: knobX + height)
                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.28), radius: 1.5, y: 0.5)
                    .frame(width: height, height: height)
                    .offset(x: knobX)
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(white: 0.42))
                        .frame(width: height, height: height)
                }
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                // Map so the knob centre follows the pointer.
                onChange(min(1, max(0, Double((g.location.x - height / 2) / max(1, w - height)))))
            })
        }
        .frame(height: height)
    }
}

/// Titled slider module (Display / Sound); the title opens the detail page.
struct SliderModule: View {
    @EnvironmentObject private var m: ResourceMonitor
    let id: String
    let title: String
    let value: Double
    let symbol: String
    let page: DetailSection
    let onChange: (Double) -> Void

    var body: some View {
        Platter {
            VStack(alignment: .leading, spacing: 7) {
                Button {
                    m.hovered = nil
                    m.page = page
                } label: {
                    HStack {
                        Text(title).font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .opacity(m.hovered == id ? 1 : 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { m.hovered = id } else if m.hovered == id { m.hovered = nil }
                }
                .help("\(title) 설정 보기")
                CCSlider(value: value, symbol: symbol, onChange: onChange)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }
}

/// Square tile: round toggle with a small caption (Stage Manager / Screen Mirroring look).
struct SquareToggle: View {
    @EnvironmentObject private var m: ResourceMonitor
    let id: String
    let symbol: String
    let title: String
    let on: Bool
    var busy = false
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(on ? Theme.accent : Theme.track)
                    Image(systemName: symbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(on ? Color.white : Color.primary)
                        .opacity(busy ? 0.4 : 1)
                }
                .frame(width: 30, height: 30)
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: Theme.moduleRadius, style: .continuous)
                    .fill(m.hovered == id ? Theme.moduleHover : Theme.moduleFill)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.moduleRadius, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .disabled(busy)
        .help(help)
        .onHover { inside in
            if inside { m.hovered = id } else if m.hovered == id { m.hovered = nil }
        }
    }
}

/// Now Playing, always shown like Control Center. Track info comes from Music/Spotify;
/// the buttons also drive any other player through the media keys.
struct NowPlayingModule: View {
    @EnvironmentObject private var m: ResourceMonitor

    var body: some View {
        let c = m.controls
        let np = c.nowPlaying
        // The app playing (or just paused) that isn't Music/Spotify: browser, video player, …
        let otherApp = m.otherPlayer
        // Music/Spotify wins only while it plays or nothing else is around.
        let other = np.map { !$0.isPlaying && (otherApp != nil || c.audioActive) } ?? true
        let playing = other ? m.otherPlaying : (np?.isPlaying ?? false)
        let media = c.browserMedia.flatMap { $0.bundleID == otherApp?.bundleIdentifier ? $0 : nil }
        let browserTitle = media?.title
        let titleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let subFont = NSFont.systemFont(ofSize: 10.5)
        Platter {
            HStack(spacing: 10) {
                Button {
                    m.openNowPlaying(other: other)
                } label: {
                    HStack(spacing: 10) {
                        Group {
                            if !other, let np {
                                artwork(np)
                            } else if other, let icon = otherApp?.icon {
                                Image(nsImage: icon).resizable()
                            } else {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.track)
                                    Image(systemName: "music.note").font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(width: 38, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            if !other, let np {
                                MarqueeText(text: np.title, font: titleFont)
                                MarqueeText(text: np.artist.isEmpty ? np.appName : np.artist, font: subFont, color: .secondary)
                            } else if let otherApp {
                                let name = otherApp.localizedName ?? "앱"
                                MarqueeText(text: browserTitle ?? (playing ? "\(name)에서 재생 중" : "\(name) · 일시 정지됨"),
                                            font: titleFont)
                                if browserTitle != nil {
                                    MarqueeText(text: [media?.artist, name].compactMap { $0 }.joined(separator: " · "),
                                                font: subFont, color: .secondary)
                                }
                            } else {
                                MarqueeText(text: playing ? "재생 중" : "재생 중인 항목 없음", font: titleFont)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(4)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(m.hovered == "np-open" && (otherApp != nil || np != nil) ? Theme.moduleHover : .clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(-4)
                .onHover { inside in
                    if inside { m.hovered = "np-open" } else if m.hovered == "np-open" { m.hovered = nil }
                }
                .help(media?.jsBlocked == true
                      ? "정확한 제목과 재생 상태를 보려면 브라우저에서 ‘Apple Events의 JavaScript 허용’을 켜세요 (Edge·Chrome: 보기 › 개발자, Safari: 개발자 메뉴)"
                      : openHelp(other: other, media: media, otherApp: otherApp))
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    transport("backward.fill", .previous, help: "이전")
                    transport(playing ? "pause.fill" : "play.fill", .playPause,
                              help: playing ? "일시 정지" : "재생", size: 15)
                    transport("forward.fill", .next, help: "다음")
                }
            }
            .padding(10)
        }
    }

    private func openHelp(other: Bool, media: BrowserMedia?, otherApp: NSRunningApplication?) -> String {
        if !other, let np = m.controls.nowPlaying { return "\(np.appName) 열기" }
        if media != nil { return "재생 중인 탭으로 이동" }
        return otherApp.map { "\($0.localizedName ?? "앱") 열기" } ?? ""
    }

    @ViewBuilder private func artwork(_ np: NowPlaying) -> some View {
        if let art = m.controls.artwork {
            Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: np.bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        } else {
            Image(systemName: "music.note")
        }
    }

    private func transport(_ symbol: String, _ cmd: MediaCommand, help: String, size: CGFloat = 12) -> some View {
        let id = "np-" + cmd.rawValue
        return Button { m.sendMedia(cmd) } label: {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 26, height: 26)
                .background(Circle().fill(m.hovered == id ? Theme.moduleHover : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { inside in
            if inside { m.hovered = id } else if m.hovered == id { m.hovered = nil }
        }
    }
}

// MARK: - Detail pages

struct SoundDetail: View {
    @EnvironmentObject private var m: ResourceMonitor

    var body: some View {
        let c = m.controls
        let v = c.muted ? 0 : (c.volume ?? 0)
        DetailHeader(title: "사운드", value: c.volume == nil ? "—" : "\(Int((v * 100).rounded()))%",
                     caption: c.currentOutput?.name ?? "출력 기기 없음",
                     symbol: volumeSymbol(v), symbolActive: v > 0)
        if c.volume != nil {
            HStack(spacing: 8) {
                Button { m.toggleMute() } label: {
                    Image(systemName: volumeSymbol(v)).font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary).frame(width: 18)
                }
                .buttonStyle(.plain)
                .help(c.muted ? "음소거 해제" : "음소거")
                CCSlider(value: Double(v), symbol: volumeSymbol(v)) { m.setVolume(Float($0)) }
            }
        } else {
            Text("이 기기는 Mac에서 음량을 조절할 수 없어요").font(.system(size: 11)).foregroundStyle(.secondary)
        }
        SubHeading(text: "출력")
        VStack(spacing: 0) {
            ForEach(c.outputs) { out in
                SelectRow(id: "out-\(out.id)", symbol: out.symbol, title: out.name, selected: out.id == c.output) {
                    m.selectOutput(out.id)
                }
            }
        }
        LinkRow(title: "사운드 설정…") { m.openSoundSettings(); m.actions.close() }
    }
}

struct DisplayDetail: View {
    @EnvironmentObject private var m: ResourceMonitor

    var body: some View {
        let c = m.controls
        DetailHeader(title: "디스플레이", value: c.brightness.map { "\(Int(($0 * 100).rounded()))%" } ?? "—",
                     caption: "밝기", symbol: "sun.max.fill")
        if let b = c.brightness {
            CCSlider(value: Double(b), symbol: "sun.max.fill") { m.setBrightness(Float($0)) }
        } else {
            Text("밝기를 조절할 수 있는 내장 디스플레이가 없어요").font(.system(size: 11)).foregroundStyle(.secondary)
        }
        HStack {
            Label("다크 모드", systemImage: "circle.lefthalf.filled").font(.system(size: 12))
            Spacer()
            Toggle("", isOn: Binding(get: { c.dark }, set: { _ in m.toggleDarkMode() }))
                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                .disabled(!c.canSetDark)
        }
        SubHeading(text: "연결된 디스플레이")
        VStack(spacing: 5) {
            ForEach(c.displays) { d in
                HStack(spacing: 7) {
                    Image(systemName: d.builtIn ? "laptopcomputer" : "display")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: 16)
                    Text(d.name).lineLimit(1)
                    Spacer()
                    if d.main { Text("주 디스플레이").font(.system(size: 10)).foregroundStyle(.secondary) }
                }
                .font(.system(size: 11.5))
            }
        }
        if c.displays.count > 1 {
            HStack {
                Label("화면 미러링", systemImage: "rectangle.on.rectangle").font(.system(size: 12))
                Spacer()
                Toggle("", isOn: Binding(get: { c.mirrored }, set: { _ in m.toggleMirroring() }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
        }
        Text("AirPlay 기기로 미러링하려면 디스플레이 설정에서 ‘+’를 눌러 추가하세요")
            .font(.system(size: 10.5)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        LinkRow(title: "디스플레이 설정…") { m.openDisplaySettings(); m.actions.close() }
    }
}

/// Selectable list row with checkmark (output devices).
struct SelectRow: View {
    @EnvironmentObject private var m: ResourceMonitor
    let id: String
    let symbol: String
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5))
                    .foregroundStyle(selected ? Theme.accent : .secondary)
                    .frame(width: 16)
                Text(title).lineLimit(1).fontWeight(selected ? .semibold : .regular)
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Theme.accent)
                }
            }
            .font(.system(size: 11.5))
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(m.hovered == id && !selected ? Theme.moduleHover : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -5)
        .onHover { inside in
            if inside { m.hovered = id } else if m.hovered == id { m.hovered = nil }
        }
    }
}

struct LinkRow: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Text(title).font(.system(size: 11)) }
            .buttonStyle(.link)
            .padding(.top, 2)
    }
}

/// One line of text that, when wider than its space, pauses and then scrolls sideways in a
/// loop (time-based, no view state). Only animates while the panel is open.
struct MarqueeText: View {
    @EnvironmentObject private var m: ResourceMonitor
    let text: String
    let font: NSFont
    var color: Color = .primary
    private let gap: CGFloat = 36
    private let speed: CGFloat = 28   // pt/s
    private let pause: Double = 2

    var body: some View {
        let textWidth = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        GeometryReader { geo in
            let w = geo.size.width
            if textWidth <= w {
                label
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !m.panelOpen)) { ctx in
                    let cycle = pause + Double((textWidth + gap) / speed)
                    let t = ctx.date.timeIntervalSince(m.panelOpenedAt).truncatingRemainder(dividingBy: cycle)
                    let x = t < pause ? 0 : CGFloat(t - pause) * speed
                    HStack(spacing: gap) { label; label }
                        .offset(x: -x)
                        .frame(width: w, alignment: .leading)
                }
                .clipped()
                .mask(
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04),
                                           .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                )
            }
        }
        .frame(height: ceil(font.ascender - font.descender + font.leading) + 1)
    }

    private var label: some View {
        Text(text).font(Font(font)).foregroundStyle(color).lineLimit(1).fixedSize()
    }
}
