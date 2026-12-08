import Foundation
import IOBluetooth

/// A nearby device that is not paired yet.
struct BTNearby: Identifiable, Equatable {
    var address: String
    var name: String?
    var major: UInt32
    var minor: UInt32
    var id: String { address }

    var displayName: String { name ?? "이름 없는 기기 (\(address.suffix(5)))" }

    var symbol: String {
        switch major {
        case 0x04:   // audio/video
            return minor == 0x05 || minor == 0x0A ? "hifispeaker" : "headphones"
        case 0x05:   // peripheral: minor bits 4/5 = keyboard/pointing
            if minor & 0x10 != 0 { return "keyboard" }
            if minor & 0x20 != 0 { return "computermouse" }
            return minor & 0x0F == 0x01 || minor & 0x0F == 0x02 ? "gamecontroller" : "dot.radiowaves.left.and.right"
        case 0x02: return "iphone"
        case 0x01: return "laptopcomputer"
        case 0x07: return "applewatch"
        default: return "dot.radiowaves.left.and.right"
        }
    }
}

struct BTPairState {
    var scanning = false
    var found: [BTNearby] = []
    /// Address of the device being paired.
    var pairing: String?
    var prompt: Prompt?
    var pin = ""
    var error: String?

    enum Prompt: Equatable {
        /// Legacy PIN: the user types it here (often 0000).
        case pin
        /// Both sides show this number; the user confirms it matches.
        case confirm(UInt32)
        /// Type this number on the device's own keyboard, then Return.
        case passkey(UInt32)
    }
}

/// Inquiry (search) and pairing. IOBluetooth delivers both delegates on the main run loop.
@MainActor
final class BluetoothPairing: NSObject {
    private unowned let monitor: ResourceMonitor
    private var inquiry: IOBluetoothDeviceInquiry?
    private var pair: IOBluetoothDevicePair?
    /// The Bluetooth page is open: keep searching, restarting each inquiry when it ends.
    private var keepScanning = false

    init(monitor: ResourceMonitor) {
        self.monitor = monitor
    }

    func startScan() {
        keepScanning = true
        guard inquiry == nil, pair == nil else { return }
        monitor.btPair.error = nil
        let q = IOBluetoothDeviceInquiry(delegate: self)!
        q.updateNewDeviceNames = true
        q.inquiryLength = 12
        q.searchType = kIOBluetoothDeviceSearchClassic.rawValue | kIOBluetoothDeviceSearchLE.rawValue
        let r = q.start()
        guard r == kIOReturnSuccess else {
            monitor.btPair.error = "주변 기기를 검색할 수 없어요 (오류 \(String(format: "0x%08X", UInt32(bitPattern: r))))"
            return
        }
        inquiry = q
        monitor.btPair.scanning = true
        debugLog("inquiry started")
    }

    func stopScan() {
        keepScanning = false
        inquiry?.stop()
        inquiry = nil
        monitor.btPair.scanning = false
    }

    func startPairing(_ address: String) {
        guard pair == nil, let device = IOBluetoothDevice(addressString: address) else { return }
        // An inquiry running in parallel makes paging unreliable; resume it after pairing.
        let resume = keepScanning
        stopScan()
        keepScanning = resume
        let p = IOBluetoothDevicePair(device: device)!
        p.delegate = self
        monitor.btPair.pairing = address
        monitor.btPair.prompt = nil
        monitor.btPair.error = nil
        let r = p.start()
        guard r == kIOReturnSuccess else {
            finish(error: "페어링을 시작할 수 없어요 (오류 \(String(format: "0x%08X", UInt32(bitPattern: r))))")
            return
        }
        pair = p
    }

    func cancelPairing() {
        pair?.stop()
        finish(error: nil)
    }

    func submitPIN() {
        let digits = Array(monitor.btPair.pin.utf8.prefix(16))
        guard let pair, !digits.isEmpty else { return }
        var code = BluetoothPINCode()
        withUnsafeMutableBytes(of: &code) { buf in
            for (i, b) in digits.enumerated() { buf[i] = b }
        }
        pair.replyPINCode(digits.count, pinCode: &code)
        monitor.btPair.prompt = nil
    }

    func confirm(_ ok: Bool) {
        pair?.replyUserConfirmation(ok)
        monitor.btPair.prompt = nil
        if !ok { cancelPairing() }
    }

    private func finish(error: String?) {
        pair = nil
        monitor.btPair.pairing = nil
        monitor.btPair.prompt = nil
        monitor.btPair.pin = ""
        if let error { monitor.btPair.error = error }
        if keepScanning { startScan() }
    }

    private func debugLog(_ msg: String) {
        if ProcessInfo.processInfo.environment["RM_DEBUG"] != nil { NSLog("bt-pair: %@", msg) }
    }

    private func upsert(_ device: IOBluetoothDevice) {
        debugLog("found \(device.addressString ?? "?") name=\(device.name ?? "-") class=\(device.deviceClassMajor)/\(device.deviceClassMinor) paired=\(device.isPaired())")
        guard let address = device.addressString, !device.isPaired() else { return }
        // Until the name request answers, IOBluetooth reports the address as the name.
        let name = device.name.flatMap { n -> String? in
            let isAddress = n.range(of: "^([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}$", options: .regularExpression) != nil
            return n.isEmpty || isAddress ? nil : n
        }
        let item = BTNearby(address: address, name: name,
                            major: UInt32(device.deviceClassMajor), minor: UInt32(device.deviceClassMinor))
        var found = monitor.btPair.found
        if let i = found.firstIndex(where: { $0.address == address }) {
            if item.name != nil || found[i].name == nil { found[i] = item }
        } else {
            found.append(item)
        }
        // Named devices first; unnamed ones are usually far away or not discoverable for long.
        monitor.btPair.found = found.sorted { a, b in
            if (a.name == nil) != (b.name == nil) { return a.name != nil }
            return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
        }
    }
}

extension BluetoothPairing: IOBluetoothDeviceInquiryDelegate {
    nonisolated func deviceInquiryDeviceFound(_ sender: IOBluetoothDeviceInquiry!, device: IOBluetoothDevice!) {
        MainActor.assumeIsolated { if let device { upsert(device) } }
    }

    nonisolated func deviceInquiryDeviceNameUpdated(_ sender: IOBluetoothDeviceInquiry!, device: IOBluetoothDevice!,
                                                    devicesRemaining: UInt32) {
        MainActor.assumeIsolated { if let device { upsert(device) } }
    }

    nonisolated func deviceInquiryComplete(_ sender: IOBluetoothDeviceInquiry!, error: IOReturn, aborted: Bool) {
        MainActor.assumeIsolated {
            debugLog("inquiry complete error=\(error) aborted=\(aborted)")
            guard inquiry === sender else { return }
            inquiry = nil
            monitor.btPair.scanning = false
            // An inquiry ends after its window (often with a non-zero HCI status such as 0x01,
            // which is not a failure). While the page is open, simply search again.
            if !aborted, keepScanning, pair == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    if self.keepScanning, self.inquiry == nil, self.pair == nil { self.startScan() }
                }
            }
        }
    }
}

extension BluetoothPairing: IOBluetoothDevicePairDelegate {
    nonisolated func devicePairingPINCodeRequest(_ sender: Any!) {
        MainActor.assumeIsolated {
            monitor.btPair.pin = ""
            monitor.btPair.prompt = .pin
        }
    }

    nonisolated func devicePairingUserConfirmationRequest(_ sender: Any!, numericValue: BluetoothNumericValue) {
        MainActor.assumeIsolated { monitor.btPair.prompt = .confirm(numericValue) }
    }

    nonisolated func devicePairingUserPasskeyNotification(_ sender: Any!, passkey: BluetoothPasskey) {
        MainActor.assumeIsolated { monitor.btPair.prompt = .passkey(passkey) }
    }

    nonisolated func devicePairingFinished(_ sender: Any!, error: IOReturn) {
        MainActor.assumeIsolated {
            guard let address = monitor.btPair.pairing else { return }
            let name = monitor.btPair.found.first { $0.address == address }?.displayName ?? address
            if error == kIOReturnSuccess {
                monitor.btPair.found.removeAll { $0.address == address }
                finish(error: nil)
                // Pairing leaves the link up for most devices; make sure profiles connect.
                monitor.connectBluetooth(BTDevice(name: name, address: address, minorType: "", connected: false, batteries: []))
            } else {
                finish(error: "‘\(name)’ 페어링에 실패했어요. 기기가 페어링 모드인지 확인하세요 (오류 \(String(format: "0x%08X", UInt32(bitPattern: error))))")
            }
        }
    }
}
