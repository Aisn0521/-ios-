import Foundation
import HealthKit

enum HealthCollector {
    private struct QuantitySpec {
        let id: HKQuantityTypeIdentifier
        let unit: HKUnit
        let label: String
        let scale: Double
    }

    private static let quantitySpecs: [QuantitySpec] = [
        QuantitySpec(id: .stepCount, unit: .count(), label: "count", scale: 1),
        QuantitySpec(id: .heartRate, unit: HKUnit(from: "count/min"), label: "count/min", scale: 1),
        QuantitySpec(id: .restingHeartRate, unit: HKUnit(from: "count/min"), label: "count/min", scale: 1),
        QuantitySpec(id: .heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), label: "ms", scale: 1),
        QuantitySpec(id: .activeEnergyBurned, unit: .kilocalorie(), label: "kcal", scale: 1),
        QuantitySpec(id: .basalEnergyBurned, unit: .kilocalorie(), label: "kcal", scale: 1),
        QuantitySpec(id: .distanceWalkingRunning, unit: .meterUnit(with: .kilo), label: "km", scale: 1),
        QuantitySpec(id: .bodyMass, unit: .gramUnit(with: .kilo), label: "kg", scale: 1),
        QuantitySpec(id: .oxygenSaturation, unit: .percent(), label: "%", scale: 100),
        QuantitySpec(id: .respiratoryRate, unit: HKUnit(from: "count/min"), label: "count/min", scale: 1)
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

        for spec in quantitySpecs {
            guard let type = HKObjectType.quantityType(forIdentifier: spec.id) else { continue }
            let samples = await quantitySamples(store: store, type: type, start: start, end: end)
            guard !samples.isEmpty else { continue }

            var sum = 0.0
            var minimum = Double.greatestFiniteMagnitude
            var maximum = -Double.greatestFiniteMagnitude
            for sample in samples {
                let value = sample.quantity.doubleValue(for: spec.unit) * spec.scale
                sum += value
                minimum = Swift.min(minimum, value)
                maximum = Swift.max(maximum, value)
            }
            let count = samples.count
            var entry: [String: Any] = [
                "count": count,
                "sum": round2(sum),
                "avg": round2(sum / Double(count)),
                "min": round2(minimum),
                "max": round2(maximum),
                "unit": spec.label
            ]

            if spec.id == .stepCount {
                var daily: [String: Double] = [:]
                for sample in samples {
                    let key = DayKey.string(sample.startDate)
                    daily[key, default: 0] += sample.quantity.doubleValue(for: spec.unit)
                }
                var dailyArray: [[String: Any]] = []
                for key in daily.keys.sorted() {
                    dailyArray.append(["date": key, "steps": Int((daily[key] ?? 0).rounded())])
                }
                entry["daily"] = dailyArray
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

    private static func quantitySamples(store: HKHealthStore, type: HKQuantityType, start: Date, end: Date) async -> [HKQuantitySample] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[HKQuantitySample], Never>) in
            let guardFlag = ResumeGuard()
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: 5000,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifiers.startDate, ascending: true)]
            ) { _, samples, _ in
                if guardFlag.claim() {
                    continuation.resume(returning: (samples as? [HKQuantitySample]) ?? [])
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
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifiers.startDate, ascending: true)]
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
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifiers.startDate, ascending: false)]
            ) { _, samples, _ in
                if guardFlag.claim() {
                    continuation.resume(returning: (samples as? [HKWorkout]) ?? [])
                }
            }
            store.execute(query)
        }
    }
}
