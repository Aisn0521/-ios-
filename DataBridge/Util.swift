import Foundation

/// 保证一个 continuation 只会被 resume 一次（部分系统回调会触发多次）。
final class ResumeGuard {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

enum ISODate {
    private static let formatter = ISO8601DateFormatter()
    static func string(_ date: Date) -> String {
        formatter.string(from: date)
    }
}

enum DayKey {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func string(_ date: Date) -> String {
        formatter.string(from: date)
    }
}

func round2(_ value: Double) -> Double {
    guard value.isFinite else { return 0 }
    return (value * 100).rounded() / 100
}
