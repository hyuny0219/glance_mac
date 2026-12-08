import Foundation
import CoreWLAN

/// A nearby network as shown in the panel (deduplicated by SSID, strongest BSS kept).
struct WiFiNetwork: Identifiable, Equatable {
    var ssid: String
    var rssi: Int
    var secure: Bool
    var known: Bool
    var band: String?
    var id: String { ssid }

    /// 0...1, same scale as `WiFiInfo.quality`.
    var quality: Double { min(1, max(0, Double(rssi + 90) / 40.0)) }
}

struct WiFiScanState {
    var networks: [WiFiNetwork] = []
    var scanning = false
    var lastScan: Date?
    /// SSID currently being joined.
    var joining: String?
    var powerBusy = false
    var error: String?
    /// Scan returned networks, but macOS hid every name (no Location permission).
    var namesHidden = false
    // UI-only state for the inline password field (@State is unavailable without Xcode's macro plugin).
    var passwordFor: String?
    var password = ""
}

/// Blocking CoreWLAN work (scan ≈ 2–4s, join ≈ 2–10s) on its own serial queue.
/// Keeps the `CWNetwork` objects from the last scan, since joining needs them.
final class WiFiService: @unchecked Sendable {   // confined to `queue`
    static let shared = WiFiService()
    let queue = DispatchQueue(label: "Glance.wifi", qos: .userInitiated)
    private var lastScan: [String: CWNetwork] = [:]

    /// True while a scan/join/power change runs. CoreWLAN status polls made meanwhile
    /// stretch a 4s scan to ~15s, so the periodic sampler skips Wi-Fi while this is set.
    var isBusy: Bool { busyLock.withLock { busyCount > 0 } }
    private let busyLock = NSLock()
    private var busyCount = 0   // guarded by busyLock

    /// Runs `work` on `queue` with `isBusy` raised.
    func run(_ work: @escaping @Sendable (WiFiService) -> Void) {
        busyLock.withLock { busyCount += 1 }
        queue.async {
            work(self)
            self.busyLock.withLock { self.busyCount -= 1 }
        }
    }

    struct ScanResult: Sendable {
        var networks: [WiFiNetwork]
        var namesHidden: Bool
        var error: String?
    }

    func scan() -> ScanResult {
        guard let iface = CWWiFiClient.shared().interface() else {
            return ScanResult(networks: [], namesHidden: false, error: "Wi-Fi 장치를 찾을 수 없어요")
        }
        let found: Set<CWNetwork>
        do {
            found = try iface.scanForNetworks(withName: nil)
        } catch {
            return ScanResult(networks: [], namesHidden: false, error: "검색 실패: \(error.localizedDescription)")
        }
        let known = Set((iface.configuration()?.networkProfiles.array as? [CWNetworkProfile] ?? [])
            .compactMap(\.ssid))
        var best: [String: CWNetwork] = [:]
        var unnamed = 0
        for n in found {
            guard let ssid = n.ssid, !ssid.isEmpty else { unnamed += 1; continue }
            if let cur = best[ssid], cur.rssiValue >= n.rssiValue { continue }
            best[ssid] = n
        }
        lastScan = best
        let list = best.map { ssid, n in
            WiFiNetwork(ssid: ssid, rssi: n.rssiValue,
                        secure: !n.supportsSecurity(.none),
                        known: known.contains(ssid),
                        band: Self.bandName(n.wlanChannel?.channelBand))
        }
        return ScanResult(networks: list, namesHidden: list.isEmpty && unnamed > 0, error: nil)
    }

    /// Returns an error message, or nil on success.
    func join(ssid: String, password: String?) -> String? {
        guard let iface = CWWiFiClient.shared().interface() else { return "Wi-Fi 장치를 찾을 수 없어요" }
        var target = lastScan[ssid]
        if target == nil {
            target = (try? iface.scanForNetworks(withName: ssid))?.max { $0.rssiValue < $1.rssiValue }
        }
        guard let network = target else { return "‘\(ssid)’ 네트워크를 찾을 수 없어요" }
        do {
            try iface.associate(to: network, password: password)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Returns an error message, or nil on success.
    func setPower(_ on: Bool) -> String? {
        guard let iface = CWWiFiClient.shared().interface() else { return "Wi-Fi 장치를 찾을 수 없어요" }
        do {
            try iface.setPower(on)
            return nil
        } catch {
            // Fallback: networksetup goes through configd and works for admin users.
            guard let name = iface.interfaceName else { return error.localizedDescription }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
            p.arguments = ["-setairportpower", name, on ? "on" : "off"]
            do {
                try p.run()
                p.waitUntilExit()
                return p.terminationStatus == 0 ? nil : error.localizedDescription
            } catch {
                return error.localizedDescription
            }
        }
    }

    private static func bandName(_ b: CWChannelBand?) -> String? {
        switch b {
        case .band2GHz: return "2.4GHz"
        case .band5GHz: return "5GHz"
        case .band6GHz: return "6GHz"
        default: return nil
        }
    }
}

extension ResourceMonitor {
    func scanWiFi() {
        guard !wifiScan.scanning, snapshot.network.wifi?.powerOn == true else { return }
        wifiScan.scanning = true
        WiFiService.shared.run { service in
            let r = service.scan()
            Task { @MainActor in
                self.wifiScan.scanning = false
                self.wifiScan.lastScan = Date()
                self.wifiScan.namesHidden = r.namesHidden
                if let e = r.error { self.wifiScan.error = e; return }
                self.wifiScan.networks = r.networks
            }
        }
    }

    /// Scan unless a recent result is still fresh.
    func scanWiFiIfStale() {
        if let t = wifiScan.lastScan, Date().timeIntervalSince(t) < 15, !wifiScan.networks.isEmpty { return }
        scanWiFi()
    }

    func setWiFiPower(_ on: Bool) {
        guard !wifiScan.powerBusy else { return }
        wifiScan.powerBusy = true
        wifiScan.error = nil
        if !on { wifiScan.networks = []; wifiScan.lastScan = nil }
        WiFiService.shared.run { service in
            let err = service.setPower(on)
            let info = NetworkSampler.wifiInfo()
            Task { @MainActor in
                self.wifiScan.powerBusy = false
                if let err { self.wifiScan.error = "Wi-Fi를 \(on ? "켤" : "끌") 수 없어요: \(err)" }
                self.applyWiFiInfo(info)
                if on, err == nil {
                    // The radio needs a moment before a scan returns anything.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.scanWiFi() }
                }
            }
        }
    }

    /// Joins `ssid`. Calls `completion(false)` when the join failed (e.g. wrong or missing password).
    func joinWiFi(_ ssid: String, password: String?, completion: @escaping @MainActor (Bool) -> Void = { _ in }) {
        guard wifiScan.joining == nil else { return }
        wifiScan.joining = ssid
        wifiScan.error = nil
        WiFiService.shared.run { service in
            let err = service.join(ssid: ssid, password: password)
            let info = NetworkSampler.wifiInfo()
            Task { @MainActor in
                self.wifiScan.joining = nil
                if let err { self.wifiScan.error = "‘\(ssid)’에 연결하지 못했어요: \(err)" }
                if let info { self.applyWiFiInfo(info) }
                completion(err == nil)
            }
        }
    }
}
