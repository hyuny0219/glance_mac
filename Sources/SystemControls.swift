import AppKit
import CoreAudio
import CoreGraphics
import IOKit.pwr_mgt
import ApplicationServices

// Control Center–style system controls. Everything here is synchronous and fast (≈ms),
// so it is called on the main thread. Private symbols are looked up at runtime: when a
// future macOS drops one, the matching control simply disappears instead of crashing.

enum PrivateSymbol {
    private static var handles: [String: UnsafeMutableRawPointer] = [:]

    static func load<T>(_ path: String, _ name: String, as _: T.Type) -> T? {
        let handle = handles[path] ?? dlopen(path, RTLD_NOW)
        guard let handle else { return nil }
        handles[path] = handle
        guard let p = dlsym(handle, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }
}

// MARK: - Bluetooth power

enum BluetoothPower {
    private static let lib = "/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth"
    private typealias Get = @convention(c) () -> Int32
    private typealias Set = @convention(c) (Int32) -> Void
    private static let getFn = PrivateSymbol.load(lib, "IOBluetoothPreferenceGetControllerPowerState", as: Get.self)
    private static let setFn = PrivateSymbol.load(lib, "IOBluetoothPreferenceSetControllerPowerState", as: Set.self)

    static var isOn: Bool? { getFn.map { $0() != 0 } }
    static var canSet: Bool { setFn != nil }
    static func set(_ on: Bool) { setFn?(on ? 1 : 0) }
}

// MARK: - Appearance

enum Appearance {
    private static let lib = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
    private typealias Get = @convention(c) () -> Bool
    private typealias Set = @convention(c) (Bool) -> Void
    private static let getFn = PrivateSymbol.load(lib, "SLSGetAppearanceThemeLegacy", as: Get.self)
    private static let setFn = PrivateSymbol.load(lib, "SLSSetAppearanceThemeLegacy", as: Set.self)

    static var isDark: Bool {
        getFn?() ?? (UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark")
    }
    static var canSet: Bool { setFn != nil }
    static func setDark(_ dark: Bool) { setFn?(dark) }
}

// MARK: - Display brightness

enum Brightness {
    private static let lib = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let getFn = PrivateSymbol.load(lib, "DisplayServicesGetBrightness", as: Get.self)
    private static let setFn = PrivateSymbol.load(lib, "DisplayServicesSetBrightness", as: Set.self)

    /// The built-in panel; external monitors need DDC and aren't supported yet.
    static var builtInDisplay: CGDirectDisplayID? {
        Displays.online().first { CGDisplayIsBuiltin($0) != 0 }
    }

    /// 0...1, or nil when there is no controllable display (e.g. lid closed, desktop Mac).
    static func get() -> Float? {
        guard let id = builtInDisplay, let getFn else { return nil }
        var v: Float = 0
        return getFn(id, &v) == 0 ? v : nil
    }

    static func set(_ value: Float) {
        guard let id = builtInDisplay else { return }
        _ = setFn?(id, min(1, max(0, value)))
    }
}

// MARK: - Displays (mirroring)

struct DisplayInfo: Identifiable, Equatable {
    var id: CGDirectDisplayID
    var name: String
    var builtIn: Bool
    var main: Bool
}

enum Displays {
    static func online() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    static func list() -> [DisplayInfo] {
        let names = Dictionary(NSScreen.screens.compactMap { s -> (CGDirectDisplayID, String)? in
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return (n.uint32Value, s.localizedName)
        }, uniquingKeysWith: { a, _ in a })
        return online().map { id in
            let builtIn = CGDisplayIsBuiltin(id) != 0
            return DisplayInfo(id: id, name: names[id] ?? (builtIn ? "내장 디스플레이" : "외장 디스플레이"),
                               builtIn: builtIn, main: CGDisplayIsMain(id) != 0)
        }
    }

    static var isMirroring: Bool { online().contains { CGDisplayIsInMirrorSet($0) != 0 } }

    /// Mirrors every display to the main one, or stops mirroring. Returns false on failure.
    @discardableResult
    static func setMirroring(_ on: Bool) -> Bool {
        let ids = online()
        let main = CGMainDisplayID()
        guard ids.count > 1 else { return false }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
        for id in ids where id != main {
            CGConfigureDisplayMirrorOfDisplay(config, id, on ? main : kCGNullDirectDisplay)
        }
        return CGCompleteDisplayConfiguration(config, .permanently) == .success
    }
}

// MARK: - Sound

struct AudioOutput: Identifiable, Equatable {
    var id: AudioDeviceID
    var name: String
    var transport: UInt32

    var symbol: String {
        let n = name.lowercased()
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            if n.contains("airpods") || n.contains("buds") || n.contains("headphone") || n.contains("beats") { return "headphones" }
            return "hifispeaker"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplay.audio"
        default: return "speaker.wave.2"
        }
    }
}

enum Audio {
    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func read<T>(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var a = addr
        guard AudioObjectHasProperty(object, &a) else { return nil }
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &a, 0, nil, &size, &value) == noErr ? value : nil
    }

    @discardableResult
    private static func write<T>(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ value: T) -> Bool {
        var a = addr
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(object, &a),
              AudioObjectIsPropertySettable(object, &a, &settable) == noErr, settable.boolValue else { return false }
        var v = value
        return AudioObjectSetPropertyData(object, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v) == noErr
    }

    static var defaultOutput: AudioDeviceID {
        read(AudioObjectID(kAudioObjectSystemObject), address(kAudioHardwarePropertyDefaultOutputDevice), AudioDeviceID(0)) ?? 0
    }

    static func setDefaultOutput(_ id: AudioDeviceID) {
        write(AudioObjectID(kAudioObjectSystemObject), address(kAudioHardwarePropertyDefaultOutputDevice), id)
        // Keep alerts on the same device, like Control Center does.
        write(AudioObjectID(kAudioObjectSystemObject), address(kAudioHardwarePropertyDefaultSystemOutputDevice), id)
    }

    static func outputs() -> [AudioOutput] {
        var a = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            // Output devices have at least one output stream.
            var sa = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
            var ss: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &sa, 0, nil, &ss) == noErr, ss > 0 else { return nil }
            let transport = read(id, address(kAudioDevicePropertyTransportType), UInt32(0)) ?? 0
            // Aggregate/virtual devices (e.g. screen recorders) are hidden, as in Control Center.
            if transport == kAudioDeviceTransportTypeAggregate || transport == kAudioDeviceTransportTypeAutoAggregate { return nil }
            var na = address(kAudioObjectPropertyName)
            var name: Unmanaged<CFString>?
            var ns = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &na, 0, nil, &ns, &name) == noErr,
                  let cf = name?.takeRetainedValue() else { return nil }
            return AudioOutput(id: id, name: cf as String, transport: transport)
        }
    }

    /// 'vmvc' (kAudioHardwareServiceDeviceProperty_VirtualMainVolume): one fader across channels.
    private static let virtualMainVolume = AudioObjectPropertySelector(0x766D_7663)

    static func volume(_ id: AudioDeviceID = defaultOutput) -> Float? {
        if let v = read(id, address(virtualMainVolume, kAudioObjectPropertyScopeOutput), Float32(0)) { return v }
        return read(id, address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput), Float32(0))
    }

    static func setVolume(_ value: Float, _ id: AudioDeviceID = defaultOutput) {
        let v = min(1, max(0, value))
        if !write(id, address(virtualMainVolume, kAudioObjectPropertyScopeOutput), Float32(v)) {
            for ch: UInt32 in [kAudioObjectPropertyElementMain, 1, 2] {
                write(id, address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, ch), Float32(v))
            }
        }
        if v > 0, isMuted(id) == true { setMuted(false, id) }
    }

    /// True while any process is sending audio to the device.
    static func isRunningSomewhere(_ id: AudioDeviceID = defaultOutput) -> Bool {
        (read(id, address(kAudioDevicePropertyDeviceIsRunningSomewhere), UInt32(0)) ?? 0) != 0
    }

    /// Apps sending audio to an output right now (macOS 14.2+; empty before). Helper processes
    /// (browser GPU/renderer, XPC services) are mapped to the app responsible for them.
    static func playingApps() -> [NSRunningApplication] {
        guard #available(macOS 14.2, *) else { return [] }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var a = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        var seen = Set<pid_t>()
        var apps: [NSRunningApplication] = []
        for id in ids {
            guard (read(id, address(kAudioProcessPropertyIsRunningOutput), UInt32(0)) ?? 0) != 0,
                  let pid = read(id, address(kAudioProcessPropertyPID), pid_t(0)), pid > 0 else { continue }
            let owner = responsiblePID(pid)
            guard owner != getpid(), seen.insert(owner).inserted,
                  let app = NSRunningApplication(processIdentifier: owner),
                  app.activationPolicy == .regular else { continue }
            apps.append(app)
        }
        return apps
    }

    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private static let responsibleFn: ResponsibleFn? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")   // RTLD_DEFAULT
            .map { unsafeBitCast($0, to: ResponsibleFn.self) }

    private static func responsiblePID(_ pid: pid_t) -> pid_t {
        guard let r = responsibleFn?(pid), r > 0 else { return pid }
        return r
    }

    static func isMuted(_ id: AudioDeviceID = defaultOutput) -> Bool? {
        read(id, address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput), UInt32(0)).map { $0 != 0 }
    }

    static func setMuted(_ muted: Bool, _ id: AudioDeviceID = defaultOutput) {
        write(id, address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput), UInt32(muted ? 1 : 0))
    }
}

// MARK: - AirDrop

enum AirDrop {
    /// "Off", "Contacts Only" or "Everyone" (as stored by sharingd); nil if unknown.
    static var mode: String? {
        CFPreferencesCopyAppValue("DiscoverableMode" as CFString, "com.apple.sharingd" as CFString) as? String
    }

    static var modeText: String {
        switch mode {
        case "Off": return "받지 않음"
        case "Contacts Only": return "연락처만"
        case "Everyone": return "모든 사람"
        default: return "열기"
        }
    }

    /// Finder's AirDrop window, where the receiving mode is chosen.
    static func openWindow() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app"))
    }

    static func send(_ urls: [URL]) {
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: urls)
    }
}

// MARK: - Keep awake

/// Prevents display sleep, like `caffeinate -d`. Released when Glance quits.
enum KeepAwake {
    private static var assertion: IOPMAssertionID?

    static var isOn: Bool { assertion != nil }

    static func set(_ on: Bool) {
        if on, assertion == nil {
            var id: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                           IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "Glance: 잠자기 방지" as CFString, &id) == kIOReturnSuccess {
                assertion = id
            }
        } else if !on, let id = assertion {
            IOPMAssertionRelease(id)
            assertion = nil
        }
    }
}

// MARK: - Screen Mirroring picker

/// There is no public API for AirPlay screen mirroring, so this opens the system's own
/// picker: it presses Control Center's menu bar item, then its Screen Mirroring button,
/// through the Accessibility API (needs the Accessibility permission).
enum ScreenMirroringPicker {
    enum Result { case opened, needsPermission, notFound }

    /// Shows the system prompt that leads to Privacy & Security › Accessibility.
    static func requestPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Blocking (polls up to ~2s for Control Center's window) — call off the main thread.
    static func open() -> Result {
        guard AXIsProcessTrusted() else { return .needsPermission }
        // macOS 27 hosts menu extras in MenuBarAgent; earlier versions in ControlCenter itself.
        let hosts = ["com.apple.MenuBarAgent", "com.apple.controlcenter"].compactMap {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0).first
        }
        var menuItem: AXUIElement?
        for host in hosts {
            let app = AXUIElementCreateApplication(host.processIdentifier)
            let roots = [attribute(app, "AXExtrasMenuBar") as! AXUIElement?].compactMap { $0 }
                + ((attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [])
            if let found = roots.lazy.compactMap({ find($0, id: "com.apple.menuextra.controlcenter") }).first {
                menuItem = found
                break
            }
        }
        guard let menuItem,
              let cc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").first
        else { return .notFound }
        AXUIElementPerformAction(menuItem, kAXPressAction as CFString)

        let ccApp = AXUIElementCreateApplication(cc.processIdentifier)
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.1)
            for w in (attribute(ccApp, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
                if let button = find(w, id: "controlcenter-screen-mirroring") {
                    AXUIElementPerformAction(button, kAXPressAction as CFString)
                    return .opened
                }
            }
        }
        AXUIElementPerformAction(menuItem, kAXPressAction as CFString)   // close Control Center again
        return .notFound
    }

    private static func attribute(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private static func find(_ e: AXUIElement, id: String, depth: Int = 0) -> AXUIElement? {
        if attribute(e, "AXIdentifier") as? String == id { return e }
        guard depth < 12 else { return nil }
        for child in (attribute(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
            if let f = find(child, id: id, depth: depth + 1) { return f }
        }
        return nil
    }
}

// MARK: - Media keys

/// Sends the keyboard's play/next/previous keys, which macOS routes to whichever app
/// owns Now Playing (browsers included). Posting events needs the Accessibility permission.
enum MediaKeys {
    enum Key: Int32 {
        case playPause = 16   // NX_KEYTYPE_PLAY
        case next = 17        // NX_KEYTYPE_NEXT
        case previous = 18    // NX_KEYTYPE_PREVIOUS
    }

    static func send(_ key: Key) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((key.rawValue << 16) | ((down ? 0xA : 0xB) << 8))
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags,
                                           timestamp: 0, windowNumber: 0, context: nil,
                                           subtype: 8, data1: data1, data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}

// MARK: - Sleep with the lid closed

/// `pmset disablesleep`: keeps the Mac awake with the lid closed (and stops idle sleep),
/// with or without an external display. Changing it needs an administrator password.
enum LidSleep {
    /// Blocking (runs pmset) — call off the main thread.
    static func isDisabled() -> Bool? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-g"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        // " SleepDisabled\t\t1" — tab-separated; the line may be missing when never set.
        for line in out.split(separator: "\n") where line.contains("SleepDisabled") {
            return line.split(whereSeparator: \.isWhitespace).last == "1"
        }
        return false
    }

    // Touch ID path: a one-line sudoers rule (installed once with the admin password) lets
    // this user run exactly these two pmset commands without a password; Glance asks for
    // Touch ID itself before running them.
    static let rulePath = "/etc/sudoers.d/glance"
    private static func command(_ disabled: Bool) -> [String] { ["/usr/bin/pmset", "-a", "disablesleep", disabled ? "1" : "0"] }

    /// Blocking. True when sudo already allows both commands without a password.
    static var ruleInstalled: Bool {
        FileManager.default.fileExists(atPath: rulePath)
            && sudo(["-n", "-l"] + command(true)) == 0 && sudo(["-n", "-l"] + command(false)) == 0
    }

    /// Blocking. Runs pmset through the sudoers rule. Returns an error message, nil on success.
    static func setWithRule(_ disabled: Bool) -> String? {
        sudo(["-n"] + command(disabled)) == 0 ? nil : "sudo 규칙으로 실행하지 못했어요"
    }

    /// Blocking (admin password prompt). Validates the rule with visudo before installing it.
    /// Returns an error message, "" when cancelled, nil on success.
    static func installRule() -> String? {
        let user = NSUserName()
        guard user.range(of: "^[A-Za-z_][A-Za-z0-9_.-]*$", options: .regularExpression) != nil else {
            return "사용자 이름에 sudoers에 쓸 수 없는 문자가 있어요"
        }
        let rule = "\(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
        let script = """
        t=$(/usr/bin/mktemp) && \
        /usr/bin/printf '%s\\n' '# Installed by Glance: clamshell toggle without a password (Glance asks for Touch ID).' '\(rule)' > "$t" && \
        /usr/sbin/visudo -cf "$t" >/dev/null && \
        /usr/bin/install -m 0440 -o root -g wheel "$t" \(rulePath); r=$?; /bin/rm -f "$t"; exit $r
        """
        return admin(script, prompt: "Glance가 클램쉘 설정을 Touch ID로 켜고 끌 수 있도록 sudo 규칙을 설치합니다. (pmset disablesleep 두 명령만 허용)")
    }

    /// Blocking (admin password prompt). Returns an error message, "" when cancelled, nil on success.
    static func removeRule() -> String? {
        admin("/bin/rm -f \(rulePath)", prompt: "Glance의 클램쉘 sudo 규칙을 제거합니다.")
    }

    /// Blocking (admin password prompt) — the fallback when no rule is installed.
    static func set(_ disabled: Bool) -> String? {
        admin(command(disabled).joined(separator: " "), prompt: "클램쉘 설정을 바꾸려면 관리자 암호가 필요합니다.")
    }

    private static func admin(_ shell: String, prompt: String) -> String? {
        func esc(_ x: String) -> String { x.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        let src = "do shell script \"\(esc(shell))\" with prompt \"\(esc(prompt))\" with administrator privileges"
        var err: NSDictionary?
        _ = NSAppleScript(source: src)?.executeAndReturnError(&err)
        guard let err else { return nil }
        if (err[NSAppleScript.errorNumber] as? Int) == -128 { return "" }   // user cancelled
        return err[NSAppleScript.errorMessage] as? String ?? "알 수 없는 오류"
    }

    private static func sudo(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}
