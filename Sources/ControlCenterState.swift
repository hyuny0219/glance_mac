import AppKit
import CoreAudio
import ApplicationServices
import LocalAuthentication

/// Live state of the Control Center–style controls. Read while the panel is open.
struct ControlsState {
    var btPower: Bool?
    var btPowerBusy = false
    var dark = false
    var canSetDark = false
    var keepAwake = false
    /// `pmset disablesleep` — nil until read.
    var lidAwake: Bool?
    var lidBusy = false
    /// /etc/sudoers.d/glance is installed and working (Touch ID path).
    var lidRule = false
    /// Some app is playing audio (any player, not just Music/Spotify).
    var audioActive = false
    /// Apps making sound now (CoreAudio process list, macOS 14.2+).
    var audioApps: [NSRunningApplication] = []
    /// The playing tab when the sound comes from a browser.
    var browserMedia: BrowserMedia?
    /// Last non-Music/Spotify app heard playing; kept after it pauses so it can be resumed.
    var recentPlayer: NSRunningApplication?
    /// What the user just pressed for that app, valid while its sound state is unchanged.
    var playOverride: (bundleID: String?, playing: Bool, sounding: Bool)?
    /// nil = no controllable display.
    var brightness: Float?
    /// nil = the output device has no volume control.
    var volume: Float?
    var muted = false
    var outputs: [AudioOutput] = []
    var output: AudioDeviceID = 0
    var displays: [DisplayInfo] = []
    var mirrored = false
    var airdropMode: String?
    var nowPlaying: NowPlaying?
    var artwork: NSImage?
    var error: String?

    var currentOutput: AudioOutput? { outputs.first { $0.id == output } }
}

extension ResourceMonitor {
    /// Called when the panel opens and on every sample while it stays open.
    func refreshControls() {
        var c = controls
        if !c.btPowerBusy { c.btPower = BluetoothPower.isOn }
        c.dark = Appearance.isDark
        c.canSetDark = Appearance.canSet
        c.brightness = Brightness.get()
        c.output = Audio.defaultOutput
        c.volume = Audio.volume(c.output)
        c.muted = Audio.isMuted(c.output) ?? false
        c.audioActive = Audio.isRunningSomewhere(c.output)
        c.audioApps = Audio.playingApps()
        let players = Set(NowPlayingService.players.map(\.id))
        if let app = c.audioApps.first(where: { !players.contains($0.bundleIdentifier ?? "") }) { c.recentPlayer = app }
        c.outputs = Audio.outputs()
        c.displays = Displays.list()
        c.mirrored = Displays.isMirroring
        c.airdropMode = AirDrop.mode
        c.keepAwake = KeepAwake.isOn
        controls = c
        refreshNowPlaying()
    }

    func toggleWiFi() {
        setWiFiPower(!(snapshot.network.wifi?.powerOn ?? false))
    }

    func toggleBluetoothPower() {
        guard !controls.btPowerBusy, BluetoothPower.canSet else { return }
        let on = !(controls.btPower ?? snapshot.bluetooth.poweredOn)
        controls.btPower = on
        controls.btPowerBusy = true
        BluetoothPower.set(on)
        // The controller takes a moment to change state; re-read after it settles.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            self.controls.btPowerBusy = false
            self.controls.btPower = BluetoothPower.isOn
            if self.controls.btPower != on {
                self.controls.error = "블루투스를 \(on ? "켤" : "끌") 수 없어요"
            }
            self.refreshBluetooth()
        }
    }

    func toggleDarkMode() {
        let dark = !Appearance.isDark
        Appearance.setDark(dark)
        controls.dark = dark
    }

    /// pmset is a process launch, so this runs when the panel opens, not on every sample.
    func refreshLidState() {
        DispatchQueue.global(qos: .utility).async {
            let v = LidSleep.isDisabled()
            let rule = LidSleep.ruleInstalled
            Task { @MainActor in
                self.controls.lidRule = rule
                if !self.controls.lidBusy { self.controls.lidAwake = v }
            }
        }
    }

    /// With the sudoers rule installed: Touch ID, then `sudo -n pmset`. Without it: install the
    /// rule once (admin password), which also applies this first change.
    func toggleLidAwake() {
        guard !controls.lidBusy else { return }
        let on = !(controls.lidAwake ?? false)
        controls.lidBusy = true
        actions.close()   // the auth prompt would close the panel anyway
        DispatchQueue.global(qos: .userInitiated).async {
            if LidSleep.ruleInstalled {
                Task { @MainActor in
                    let ctx = LAContext()
                    ctx.localizedFallbackTitle = "암호 사용"
                    ctx.evaluatePolicy(.deviceOwnerAuthentication,
                                       localizedReason: on ? "덮개를 닫아도 잠자지 않게 합니다" : "덮개를 닫으면 다시 잠자게 합니다") { ok, error in
                        guard ok else {
                            let cancelled = (error as? LAError).map { [.userCancel, .appCancel, .systemCancel].contains($0.code) } ?? false
                            Task { @MainActor in self.finishLid(cancelled ? "" : "인증하지 못했어요") }
                            return
                        }
                        DispatchQueue.global(qos: .userInitiated).async {
                            let err = LidSleep.setWithRule(on)
                            Task { @MainActor in self.finishLid(err) }
                        }
                    }
                }
            } else {
                var err = LidSleep.installRule()
                if err == nil, !LidSleep.ruleInstalled { err = "sudo 규칙을 설치했지만 확인되지 않아요" }
                if err == nil { err = LidSleep.setWithRule(on) }
                else if err != "" {
                    // Rule install failed for another reason: fall back to the password path.
                    err = LidSleep.set(on)
                }
                Task { @MainActor in self.finishLid(err) }
            }
        }
    }

    private func finishLid(_ err: String?) {
        DispatchQueue.global(qos: .utility).async {
            let now = LidSleep.isDisabled()
            let rule = LidSleep.ruleInstalled
            Task { @MainActor in
                self.controls.lidBusy = false
                self.controls.lidAwake = now
                self.controls.lidRule = rule
                if let err, !err.isEmpty { self.controls.error = "클램쉘 설정을 바꾸지 못했어요: \(err)" }
            }
        }
    }

    func removeLidRule() {
        DispatchQueue.global(qos: .userInitiated).async {
            let err = LidSleep.removeRule()
            let rule = LidSleep.ruleInstalled
            Task { @MainActor in
                self.controls.lidRule = rule
                if let err, !err.isEmpty { self.controls.error = "sudo 규칙을 제거하지 못했어요: \(err)" }
            }
        }
    }

    /// Media keys reach any player but need the Accessibility permission.
    func sendMediaKey(_ key: MediaKeys.Key) {
        guard AXIsProcessTrusted() else {
            controls.error = "다른 앱의 재생을 제어하려면 손쉬운 사용 권한이 필요해요. 시스템 설정에서 Glance를 허용해 주세요"
            ScreenMirroringPicker.requestPermission()
            return
        }
        MediaKeys.send(key)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.refreshControls() }
    }

    func toggleKeepAwake() {
        KeepAwake.set(!KeepAwake.isOn)
        controls.keepAwake = KeepAwake.isOn
    }

    func setBrightness(_ v: Float) {
        controls.brightness = v
        Brightness.set(v)
    }

    func setVolume(_ v: Float) {
        controls.volume = v
        if v > 0 { controls.muted = false }
        Audio.setVolume(v, controls.output)
    }

    func toggleMute() {
        let m = !controls.muted
        Audio.setMuted(m, controls.output)
        controls.muted = Audio.isMuted(controls.output) ?? m
    }

    func selectOutput(_ id: AudioDeviceID) {
        Audio.setDefaultOutput(id)
        refreshControls()
    }

    func toggleMirroring() {
        let on = !controls.mirrored
        if !Displays.setMirroring(on) {
            controls.error = "디스플레이 미러링을 \(on ? "켤" : "끌") 수 없어요"
        }
        // The display reconfiguration finishes asynchronously.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.refreshControls() }
    }

    /// Opens the system Screen Mirroring device list (Control Center's own picker).
    func openScreenMirroring() {
        actions.close()
        DispatchQueue.global(qos: .userInitiated).async {
            let result = ScreenMirroringPicker.open()
            Task { @MainActor in
                switch result {
                case .opened: break
                case .needsPermission:
                    self.controls.error = "화면 미러링 목록을 열려면 손쉬운 사용 권한이 필요해요. 시스템 설정에서 Glance를 허용한 뒤 다시 눌러 주세요"
                    ScreenMirroringPicker.requestPermission()
                case .notFound:
                    self.controls.error = "제어 센터의 화면 미러링 메뉴를 찾지 못해 디스플레이 설정을 열었어요"
                    self.openDisplaySettings()
                }
            }
        }
    }

    func openDisplaySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!)
    }

    func openSoundSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
    }
}
