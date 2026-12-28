import Foundation
import CoreMotion

enum MotionCollector {
    static func collect(days: Int) async -> [String: Any] {
        var result: [String: Any] = [:]
        let calendar = Calendar.current
        let now = Date()
        let startOfRange = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -(days - 1), to: now) ?? now)

        if CMPedometer.isStepCountingAvailable() {
            let pedometer = CMPedometer()
            if let data = await pedometerData(pedometer: pedometer, from: startOfRange, to: now) {
                result["steps"] = Int(data.numberOfSteps.intValue)
                if let distance = data.distance {
                    result["distanceMeters"] = round2(distance.doubleValue)
                }
                if let floors = data.floorsAscended {
                    result["floorsAscended"] = Int(floors.intValue)
                }
                if let pace = data.averageActivePace {
                    result["averageActivePaceSecondsPerMeter"] = round2(pace.doubleValue)
                }
            }

            var daily: [[String: Any]] = []
            var cursor = startOfRange
            var iterations = 0
            while cursor < now && iterations < 120 {
                iterations += 1
                let next = calendar.date(byAdding: .day, value: 1, to: cursor) ?? now
                let dayEnd = min(next, now)
                if dayEnd <= cursor { break }
                if let data = await pedometerData(pedometer: pedometer, from: cursor, to: dayEnd) {
                    daily.append(["date": DayKey.string(cursor), "steps": Int(data.numberOfSteps.intValue)])
                }
                cursor = dayEnd
            }
            result["dailySteps"] = daily
        } else {
            result["pedometerError"] = "设备不支持计步"
        }

        if CMMotionActivityManager.isActivityAvailable() {
            let manager = CMMotionActivityManager()
            let activities: [CMMotionActivity]? = await withCheckedContinuation { (continuation: CheckedContinuation<[CMMotionActivity]?, Never>) in
                let guardFlag = ResumeGuard()
                manager.queryActivityStarting(from: startOfRange, to: now, to: .main) { list, _ in
                    if guardFlag.claim() {
                        continuation.resume(returning: list)
                    }
                }
            }
            if let activities = activities, !activities.isEmpty {
                var counts: [String: Int] = [:]
                for activity in activities {
                    if activity.stationary {
                        counts["stationary", default: 0] += 1
                    } else if activity.walking {
                        counts["walking", default: 0] += 1
                    } else if activity.running {
                        counts["running", default: 0] += 1
                    } else if activity.cycling {
                        counts["cycling", default: 0] += 1
                    } else if activity.automotive {
                        counts["automotive", default: 0] += 1
                    } else {
                        counts["unknown", default: 0] += 1
                    }
                }
                result["activitySegments"] = counts
            }
        }

        if result.isEmpty {
            result["error"] = "未获取到运动数据（可能未授权运动与健身）"
        }
        return result
    }

    private static func pedometerData(pedometer: CMPedometer, from: Date, to: Date) async -> CMPedometerData? {
        await withCheckedContinuation { (continuation: CheckedContinuation<CMPedometerData?, Never>) in
            let guardFlag = ResumeGuard()
            pedometer.queryPedometerData(from: from, to: to) { data, _ in
                if guardFlag.claim() {
                    continuation.resume(returning: data)
                }
            }
        }
    }
}
