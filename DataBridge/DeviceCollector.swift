import Foundation
import UIKit
import Network

enum DeviceCollector {
    static func collect() async -> [String: Any] {
        var result: [String: Any] = [:]
        let device = UIDevice.current

        result["model"] = device.model
        result["systemName"] = device.systemName
        result["systemVersion"] = device.systemVersion
        result["deviceName"] = device.name
        if let vendorID = device.identifierForVendor?.uuidString {
            result["vendorID"] = vendorID
        }
        result["locale"] = Locale.current.identifier
        result["timeZone"] = TimeZone.current.identifier
        result["preferredLanguages"] = Locale.preferredLanguages

        device.isBatteryMonitoringEnabled = true
        let level = device.batteryLevel
        if level >= 0 {
            result["batteryLevel"] = round2(Double(level))
        }
        switch device.batteryState {
        case .charging:
            result["batteryState"] = "charging"
        case .full:
            result["batteryState"] = "full"
        case .unplugged:
            result["batteryState"] = "unplugged"
        case .unknown:
            result["batteryState"] = "unknown"
        @unknown default:
            result["batteryState"] = "unknown"
        }

        if let attributes = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()) {
            if let total = attributes[.systemSize] as? NSNumber {
                result["diskTotalBytes"] = total.int64Value
            }
            if let free = attributes[.systemFreeSize] as? NSNumber {
                result["diskFreeBytes"] = free.int64Value
            }
        }
        result["physicalMemoryBytes"] = ProcessInfo.processInfo.physicalMemory
        result["processorCount"] = ProcessInfo.processInfo.processorCount
        result["thermalState"] = thermalStateString(ProcessInfo.processInfo.thermalState)
        result["isLowPowerMode"] = ProcessInfo.processInfo.isLowPowerModeEnabled
        result["uptimeSeconds"] = round2(ProcessInfo.processInfo.systemUptime)

        let screen = UIScreen.main
        result["screen"] = [
            "width": Int(screen.bounds.width),
            "height": Int(screen.bounds.height),
            "scale": Double(screen.scale),
            "brightness": round2(Double(screen.brightness))
        ]

        let network: String = await withCheckedContinuation { (continuation: CheckedContinuation<String, Never>) in
            let monitor = NWPathMonitor()
            let guardFlag = ResumeGuard()
            let queue = DispatchQueue(label: "databridge.network")
            monitor.pathUpdateHandler = { path in
                if guardFlag.claim() {
                    let label: String
                    if path.status != .satisfied {
                        label = "offline"
                    } else if path.usesInterfaceType(.wifi) {
                        label = "wifi"
                    } else if path.usesInterfaceType(.cellular) {
                        label = "cellular"
                    } else if path.usesInterfaceType(.wiredEthernet) {
                        label = "ethernet"
                    } else {
                        label = "other"
                    }
                    continuation.resume(returning: label)
                    monitor.cancel()
                }
            }
            monitor.start(queue: queue)
        }
        result["network"] = network

        return result
    }

    private static func thermalStateString(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal:
            return "nominal"
        case .fair:
            return "fair"
        case .serious:
            return "serious"
        case .critical:
            return "critical"
        @unknown default:
            return "unknown"
        }
    }
}
