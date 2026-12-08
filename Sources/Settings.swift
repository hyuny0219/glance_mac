import AppKit
import SwiftUI

/// System Settings–style grouped form, shown in its own window ("Glance 설정…").
struct SettingsForm: View {
    @EnvironmentObject private var m: ResourceMonitor

    var body: some View {
        Form {
            Section {
                Picker("표시 방식", selection: $m.menuBarStyle) {
                    ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
                }
                if m.menuBarStyle != .icon {
                    ForEach(StatusMetric.allCases) { metric in
                        Toggle(metric.title, isOn: Binding(
                            get: { m.enabledMetrics.contains(metric) },
                            set: { on in
                                if on { m.enabledMetrics.insert(metric) } else { m.enabledMetrics.remove(metric) }
                            }))
                    }
                }
            } header: {
                Text("메뉴바")
            } footer: {
                Text("공간이 부족하면 뒤쪽 항목부터 자동으로 숨겨집니다.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("일반") {
                Picker("갱신 주기", selection: $m.interval) {
                    Text("1초").tag(1.0)
                    Text("2초").tag(2.0)
                    Text("5초").tag(5.0)
                }
                Toggle("로그인 시 자동 실행", isOn: Binding(
                    get: { m.launchAtLogin },
                    set: { m.setLaunchAtLogin($0) }))
            }

            Section {
                LabeledContent("Touch ID용 sudo 규칙") {
                    if m.controls.lidRule {
                        Button("제거…") { m.removeLidRule() }
                    } else {
                        Text("설치 안 됨").foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("클램쉘")
            } footer: {
                Text("\(LidSleep.rulePath)에 pmset disablesleep 0/1 두 명령만 암호 없이 실행하는 규칙을 둡니다. 클램쉘 타일을 처음 누를 때 설치되고, 이후에는 Touch ID로 켜고 끕니다.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .frame(width: 420)
        .onAppear { m.refreshLidState() }
        .fixedSize(horizontal: false, vertical: true)
    }
}

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let monitor: ResourceMonitor

    init(monitor: ResourceMonitor) {
        self.monitor = monitor
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsForm().environmentObject(monitor))
            host.sizingOptions = .preferredContentSize
            let w = SettingsWindow(contentViewController: host)
            w.title = "Glance 설정"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Esc and ⌘W close the window (the app has no menu bar to provide ⌘W).
final class SettingsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { close() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w" {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
