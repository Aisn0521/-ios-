import Foundation
import HealthKit

enum HealthCollector {
    private struct QuantitySpec {
        let id: HKQuantityTypeIdentifier
        let unit: HKUnit
        let label: String
        let scale: Double
        let cumulative: Bool
    }

    private static let quantitySpecs: [QuantitySpec] = [
        QuantitySpec(id: .stepCount, unit: .count(), label: "count", scale: 1, cumulative: true),
        QuantitySpec(id: .distanceWalkingRunning, unit: .meterUnit(with: .kilo), label: "km", scale: 1, cumulative: true),
        QuantitySpec(id: .activeEnergyBurned, unit: .kilocalorie(), label: "kcal", scale: 1, cumulative: true),
        QuantitySpec(id: .basalEnergyBurned, unit: .kilocalorie(), label: "kcal", scale: 1, cumulative: true),
        QuantitySpec(id: .heartRate, unit: HKUnit(from: "count/min"), label: "count/min", scale: 1, cumulative: false),
        QuantitySpec(id: .restingHeartRate, unit: HKUnit(from: "count/min"), label: "count/min", scale: 1, cumulative: false),
        QuantitySpec(id: .heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), label: "ms", scale: 1, cumulative: false),
        QuantitySpec(id: .oxygenSaturation, unit: .percent(), label: "%", scale: 100, cumulative: false),
        QuantitySpec(id: .respiratoryRate, unit: HKUnit(from: "count/min"), label: "count/min", scale: 1, cumulative: false),
        QuantitySpec(id: .bodyMass, unit: .gramUnit(with: .kilo), label: "kg", scale: 1, cumulative: false)
    ]

    static func collect(days: Int) async -> [String: Any] {
        guard HKHealthStore.isHealthDataAvailable() else {
            return ["error": "本机不支持 HealthKit"]
        }
        let store = HKHealthStore()

        var readTypes = Set<HKObjectType>()
        for spec in quantitySpecs {
            if let type = HKObjectType.quantityType(forIdentifier: spec.id) {
                readTypes.insert(type)
            }
        }
        if let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
            readTypes.insert(sleepType)
        }
        readTypes.insert(HKObjectType.workoutType())

        let authError: String? = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            store.requestAuthorization(toShare: [], read: readTypes) { success, error in
                if let error = error {
                    continuation.resume(returning: "HealthKit 授权失败：\(error.localizedDescription)")
                } else if !success {
                    continuation.resume(returning: "HealthKit 未授权")
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
        if let authError = authError {
            return ["error": authError]
        }

        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -days, to: end) ?? end
        var result: [String: Any] = ["rangeDays": days]
        var metrics: [String: Any] = [:]

        // 统计查询做跨来源去重：原始样本直接求和会把 iPhone 与 Apple Watch 重复计数
        for spec in quantitySpecs {
            guard let type = HKObjectType.quantityType(forIdentifier: spec.id) else { continue }
            let options: HKStatisticsOptions = spec.cumulative
                ? [.cumulativeSum]
                : [.discreteAverage, .discreteMin, .discreteMax]
            guard let stats = await statistics(store: store, type: type, start: start, end: end, options: options) else { continue }

            var entry: [String: Any] = ["unit": spec.label]
            if let sources = stats.sources, !sources.isEmpty {
                entry["sources"] = sources.map { $0.name }
            }

            if spec.cumulative {
                guard let quantity = stats.sumQuantity() else { continue }
                entry["sum"] = round2(quantity.doubleValue(for: spec.unit) * spec.scale)
                if spec.id == .stepCount {
                    entry["daily"] = await dailyStepCounts(store: store, type: type, start: start, end: end)
                }
            } else {
                guard let average = stats.averageQuantity() else { continue }
                entry["avg"] = round2(average.doubleValue(for: spec.unit) * spec.scale)
                if let quantity = stats.minimumQuantity() {
                    entry["min"] = round2(quantity.doubleValue(for: spec.unit) * spec.scale)
                }
                if let quantity = stats.maximumQuantity() {
                    entry["max"] = round2(quantity.doubleValue(for: spec.unit) * spec.scale)
                }
            }
            metrics[spec.id.rawValue] = entry
        }

        // 睡眠
        if let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
            let samples = await categorySamples(store: store, type: sleepType, start: start, end: end)
            if !samples.isEmpty {
                var asleep: TimeInterval = 0
                var awake: TimeInterval = 0
                var inBed: TimeInterval = 0
                for sample in samples {
                    let duration = sample.endDate.timeIntervalSince(sample.startDate)
                    let value = sample.value
                    if value == HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue ||
                        value == HKCategoryValueSleepAnalysis.asleepCore.rawValue ||
                        value == HKCategoryValueSleepAnalysis.asleepDeep.rawValue ||
                        value == HKCategoryValueSleepAnalysis.asleepREM.rawValue {
                        asleep += duration
                    } else if value == HKCategoryValueSleepAnalysis.awake.rawValue {
                        awake += duration
                    } else if value == HKCategoryValueSleepAnalysis.inBed.rawValue {
                        inBed += duration
                    }
                }
                metrics["sleep"] = [
                    "asleepHours": round2(asleep / 3600),
                    "awakeHours": round2(awake / 3600),
                    "inBedHours": round2(inBed / 3600),
                    "sampleCount": samples.count
                ]
            }
        }

        // 训练
        let workouts = await workoutSamples(store: store, start: start, end: end)
        if !workouts.isEmpty {
            var items: [[String: Any]] = []
            var totalDuration: TimeInterval = 0
            var totalEnergy = 0.0
            for workout in workouts {
                totalDuration += workout.duration
                if let energy = workout.totalEnergyBurned?.doubleValue(for: .kilocalorie()) {
                    totalEnergy += energy
                }
                var item: [String: Any] = [
                    "activityTypeRaw": Int(workout.workoutActivityType.rawValue),
                    "start": ISODate.string(workout.startDate),
                    "end": ISODate.string(workout.endDate),
                    "durationMinutes": round2(workout.duration / 60)
                ]
                if let energy = workout.totalEnergyBurned?.doubleValue(for: .kilocalorie()) {
                    item["activeEnergyKcal"] = round2(energy)
                }
                if let distance = workout.totalDistance?.doubleValue(for: .meterUnit(with: .kilo)) {
                    item["distanceKm"] = round2(distance)
                }
                items.append(item)
            }
            metrics["workouts"] = [
                "count": workouts.count,
                "totalMinutes": round2(totalDuration / 60),
                "totalActiveEnergyKcal": round2(totalEnergy),
                "items": items
            ]
        }

        result["metrics"] = metrics
        return result
    }

    private static func statistics(store: HKHealthStore, type: HKQuantityType, start: Date, end: Date, options: HKStatisticsOptions) async -> HKStatistics? {
        await withCheckedContinuation { (continuation: CheckedContinuation<HKStatistics?, Never>) in
            let guardFlag = ResumeGuard()
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate, options: options) { _, stats, _ in
                if guardFlag.claim() {
                    continuation.resume(returning: stats)
                }
            }
            store.execute(query)
        }
    }

    private static func dailyStepCounts(store: HKHealthStore, type: HKQuantityType, start: Date, end: Date) async -> [[String: Any]] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[[String: Any]], Never>) in
            let guardFlag = ResumeGuard()
            let calendar = Calendar.current
            let anchor = calendar.startOfDay(for: start)
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            let query = HKStatisticsCollectionQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum,
                anchorDate: anchor,
                intervalComponents: DateComponents(day: 1)
            )
            query.initialResultsHandler = { _, collection, _ in
                guard let collection = collection else {
                    if guardFlag.claim() {
                        continuation.resume(returning: [])
                    }
                    return
                }
                var daily: [[String: Any]] = []
                collection.enumerateStatistics(from: start, to: end) { stats, _ in
                    let sum = stats.sumQuantity()?.doubleValue(for: .count()) ?? 0
                    daily.append(["date": DayKey.string(stats.startDate), "steps": Int(sum.rounded())])
                }
                if guardFlag.claim() {
                    continuation.resume(returning: daily)
                }
            }
            store.execute(query)
        }
    }

    private static func categorySamples(store: HKHealthStore, type: HKCategoryType, start: Date, end: Date) async -> [HKCategorySample] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[HKCategorySample], Never>) in
            let guardFlag = ResumeGuard()
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: 5000,
                sortDescriptors: [NSSortDescriptor(key: "startDate", ascending: true)]
            ) { _, samples, _ in
                if guardFlag.claim() {
                    continuation.resume(returning: (samples as? [HKCategorySample]) ?? [])
                }
            }
            store.execute(query)
        }
    }

    private static func workoutSamples(store: HKHealthStore, start: Date, end: Date) async -> [HKWorkout] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[HKWorkout], Never>) in
            let guardFlag = ResumeGuard()
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            let query = HKSampleQuery(
                sampleType: HKObjectType.workoutType(),
                predicate: predicate,
                limit: 200,
                sortDescriptors: [NSSortDescriptor(key: "startDate", ascending: false)]
            ) { _, samples, _ in
                if guardFlag.claim() {
                    continuation.resume(returning: (samples as? [HKWorkout]) ?? [])
                }
            }
            store.execute(query)
        }
    }
}
