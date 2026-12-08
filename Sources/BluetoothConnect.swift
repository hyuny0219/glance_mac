import Foundation
import IOBluetooth

struct BTConnectState {
    /// Address of the paired device currently being connected.
    var connecting: String?
    var error: String?
}

/// Receives IOBluetooth's async `connectionComplete:status:` callback (delivered on the main run loop).
private final class BTConnectTarget: NSObject {
    let done: (IOReturn) -> Void
    init(_ done: @escaping (IOReturn) -> Void) { self.done = done }
    @objc func connectionComplete(_ device: IOBluetoothDevice!, status: IOReturn) { done(status) }
}

extension ResourceMonitor {
    /// Connects a paired device. IOBluetooth is touched only here, so the Bluetooth
    /// permission prompt appears on the first click, not at launch.
    func connectBluetooth(_ device: BTDevice) {
        guard btConnect.connecting == nil else { return }
        guard let dev = IOBluetoothDevice(addressString: device.address) else {
            btConnect.error = "‘\(device.name)’ 기기를 찾을 수 없어요"
            return
        }
        btConnect.connecting = device.address
        btConnect.error = nil

        var finished = false
        var target: BTConnectTarget?
        let finish: (IOReturn?) -> Void = { status in
            guard !finished else { return }
            finished = true
            target = nil
            self.btConnect.connecting = nil
            if dev.isConnected() {
                // Audio profiles attach a moment after the baseband link; refresh twice.
                self.refreshBluetooth()
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.refreshBluetooth() }
            } else if status == nil {
                self.btConnect.error = "‘\(device.name)’ 연결 시간이 초과됐어요. 기기가 켜져 있고 가까이 있는지 확인하세요"
            } else {
                self.btConnect.error = "‘\(device.name)’에 연결하지 못했어요 (오류 \(String(format: "0x%08X", UInt32(bitPattern: status!))))"
            }
        }
        target = BTConnectTarget { status in MainActor.assumeIsolated { finish(status) } }
        let result = dev.openConnection(target)
        if result != kIOReturnSuccess {
            finish(result)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { finish(nil) }
    }
}
