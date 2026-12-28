import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var statuses: [String: String] = [:]
    @Published var pending: String?
    @Published var isCollecting = false
    @Published var exportURL: URL?
    @Published var summaryLine: String?
    @Published var rangeDays: Int = 7
    @Published var includeThumbnails = false

    private var snapshot: [String: Any] = [:]

    func collectAll() async {
        guard !isCollecting else { return }
        isCollecting = true
        exportURL = nil
        summaryLine = nil
        statuses = [:]

        var root: [String: Any] = [
            "schema": "databridge.v1",
            "generatedAt": ISODate.string(Date()),
            "rangeDays": rangeDays,
            "timeZone": TimeZone.current.identifier
        ]

        let sections: [(id: String, title: String)] = [
            ("health", "健康"),
            ("motion", "运动"),
            ("photos", "相册"),
            ("contacts", "通讯录"),
            ("calendar", "日历与提醒"),
            ("device", "设备状态"),
            ("location", "位置")
        ]

        for section in sections {
            pending = section.id
            statuses[section.id] = "正在采集…"

            var payload: [String: Any]
            switch section.id {
            case "health":
                payload = await HealthCollector.collect(days: rangeDays)
            case "motion":
                payload = await MotionCollector.collect(days: rangeDays)
            case "photos":
                payload = await PhotoCollector.collect(days: rangeDays, includeThumbnails: includeThumbnails)
            case "contacts":
                payload = await ContactCollector.collect(limit: 800)
            case "calendar":
                payload = await CalendarCollector.collect(days: rangeDays)
            case "device":
                payload = await DeviceCollector.collect()
            case "location":
                payload = await LocationCollector.collect()
            default:
                payload = [:]
            }

            root[section.id] = payload
            if let error = payload["error"] as? String {
                statuses[section.id] = "未完成：\(error)"
            } else {
                statuses[section.id] = "完成 · \(summarize(id: section.id, payload: payload))"
            }
        }

        pending = nil
        snapshot = root
        isCollecting = false
        writeExport()
    }

    private func summarize(id: String, payload: [String: Any]) -> String {
        switch id {
        case "health":
            if let metrics = payload["metrics"] as? [String: Any] {
                return "\(metrics.count) 项指标"
            }
            return "已返回"
        case "motion":
            if let steps = payload["steps"] {
                return "\(steps) 步"
            }
            return "已返回"
        case "photos":
            if let count = payload["returned"] {
                return "\(count) 张"
            }
            return "已返回"
        case "contacts":
            if let total = payload["total"] {
                return "\(total) 位联系人"
            }
            return "已返回"
        case "calendar":
            if let count = payload["eventCount"] {
                return "\(count) 个日程"
            }
            return "已返回"
        case "device":
            return (payload["model"] as? String) ?? "已返回"
        case "location":
            return (payload["locality"] as? String) ?? "已获取坐标"
        default:
            return "已返回"
        }
    }

    private func writeExport() {
        do {
            let data = try JSONSerialization.data(withJSONObject: snapshot, options: [.prettyPrinted, .sortedKeys])
            let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmm"
            let name = "databridge-\(formatter.string(from: Date())).json"
            let url = directory.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            exportURL = url
            summaryLine = "JSON \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)) · \(name)"
        } catch {
            exportURL = nil
            summaryLine = "导出失败：\(error.localizedDescription)"
        }
    }
}
