import Foundation
#if KEEL_ENABLE_HEALTH && canImport(HealthKit)
import HealthKit
#endif
#if canImport(KeelHarness)
import KeelHarness
#endif

/// Reads a bounded summary from Apple Health (`HKHealthStore`) for `health_summary`.
/// Strictly read-only: Keel never writes to Apple Health.
enum HealthBridge {
    enum BridgeError: LocalizedError {
        case unavailable
        case denied

        var errorDescription: String? {
            switch self {
            case .unavailable: return "Apple Health is not available on this device."
            case .denied: return "Apple Health access was not granted. Enable it in iOS Settings → Health → Data Access & Devices → Keel Mobile."
            }
        }
    }

    static func summary(days: Int) async throws -> HealthTool.Summary {
        #if KEEL_ENABLE_HEALTH && canImport(HealthKit)
        guard HKHealthStore.isHealthDataAvailable() else { throw BridgeError.unavailable }
        let store = HKHealthStore()
        var readTypes = Set<HKObjectType>()
        let stepType = HKQuantityType(.stepCount)
        let energyType = HKQuantityType(.activeEnergyBurned)
        let sleepType = HKCategoryType(.sleepAnalysis)
        let workoutType = HKObjectType.workoutType()
        readTypes.insert(stepType)
        readTypes.insert(energyType)
        readTypes.insert(sleepType)
        readTypes.insert(workoutType)

        do {
            try await store.requestAuthorization(toShare: [], read: readTypes)
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw BridgeError.denied
        }

        let calendar = Calendar.current
        let now = Date()
        let todayStart = calendar.startOfDay(for: now)
        let startDate = calendar.date(byAdding: .day, value: -(days - 1), to: todayStart) ?? todayStart

        async let stepsByDay = dailyTotals(store: store, type: stepType, unit: .count(), start: startDate, end: now, calendar: calendar)
        async let kcalByDay = dailyTotals(store: store, type: energyType, unit: .kilocalorie(), start: startDate, end: now, calendar: calendar)
        async let sleepByDay = dailySleepHours(store: store, type: sleepType, start: startDate, end: now, calendar: calendar)
        async let workouts = recentWorkouts(store: store, start: startDate, end: now)

        let steps = try await stepsByDay
        let kcal = try await kcalByDay
        let sleep = try await sleepByDay
        let workoutList = try await workouts

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"

        var daily: [HealthTool.DaySummary] = []
        for offset in 0..<days {
            guard let dayDate = calendar.date(byAdding: .day, value: offset, to: startDate) else { continue }
            let key = formatter.string(from: dayDate)
            let s = steps[key].map { Int($0.rounded()) }
            let k = kcal[key].map { Int($0.rounded()) }
            let sl = sleep[key]
            daily.append(HealthTool.DaySummary(date: key, steps: s, activeCalories: k, sleepHours: sl))
        }
        return HealthTool.Summary(days: days, daily: daily, workouts: workoutList)
        #else
        throw BridgeError.unavailable
        #endif
    }

    #if KEEL_ENABLE_HEALTH && canImport(HealthKit)
    private static func dailyTotals(
        store: HKHealthStore,
        type: HKQuantityType,
        unit: HKUnit,
        start: Date,
        end: Date,
        calendar: Calendar
    ) async throws -> [String: Double] {
        try await withCheckedThrowingContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            let interval = DateComponents(day: 1)
            let query = HKStatisticsCollectionQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum,
                anchorDate: start,
                intervalComponents: interval
            )
            query.initialResultsHandler = { _, collection, error in
                if let error {
                    // Treat empty/unauthorized gracefully as no data rather than failing the whole summary.
                    _ = error
                    continuation.resume(returning: [:])
                    return
                }
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy-MM-dd"
                var totals: [String: Double] = [:]
                collection?.enumerateStatistics(from: start, to: end) { stats, _ in
                    if let sum = stats.sumQuantity() {
                        totals[formatter.string(from: stats.startDate)] = sum.doubleValue(for: unit)
                    }
                }
                continuation.resume(returning: totals)
            }
            store.execute(query)
        }
    }

    private static func dailySleepHours(
        store: HKHealthStore,
        type: HKCategoryType,
        start: Date,
        end: Date,
        calendar: Calendar
    ) async throws -> [String: Double] {
        try await withCheckedThrowingContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: 500, sortDescriptors: nil) { _, samples, _ in
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy-MM-dd"
                let asleepValues: Set<Int> = [
                    HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
                    HKCategoryValueSleepAnalysis.asleepCore.rawValue,
                    HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
                    HKCategoryValueSleepAnalysis.asleepREM.rawValue,
                ]
                var hoursByDay: [String: Double] = [:]
                for sample in (samples as? [HKCategorySample]) ?? [] where asleepValues.contains(sample.value) {
                    let durationHours = sample.endDate.timeIntervalSince(sample.startDate) / 3600.0
                    guard durationHours > 0, durationHours <= 24 else { continue }
                    let key = formatter.string(from: calendar.startOfDay(for: sample.endDate))
                    hoursByDay[key, default: 0] += durationHours
                }
                continuation.resume(returning: hoursByDay)
            }
            store.execute(query)
        }
    }

    private static func recentWorkouts(store: HKHealthStore, start: Date, end: Date) async throws -> [HealthTool.WorkoutSummary] {
        try await withCheckedThrowingContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
            let query = HKSampleQuery(sampleType: HKObjectType.workoutType(), predicate: predicate, limit: HealthTool.maxWorkouts, sortDescriptors: [sort]) { _, samples, _ in
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy-MM-dd"
                let list = ((samples as? [HKWorkout]) ?? []).map { workout -> HealthTool.WorkoutSummary in
                    let minutes = max(1, Int((workout.duration / 60.0).rounded()))
                    let kcal = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?
                        .sumQuantity()?.doubleValue(for: .kilocalorie()).rounded()
                    return HealthTool.WorkoutSummary(
                        date: formatter.string(from: workout.startDate),
                        activity: activityName(workout.workoutActivityType),
                        minutes: minutes,
                        calories: kcal.map { Int($0) }
                    )
                }
                continuation.resume(returning: list)
            }
            store.execute(query)
        }
    }

    private static func activityName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: return "Running"
        case .walking: return "Walking"
        case .cycling: return "Cycling"
        case .swimming: return "Swimming"
        case .hiking: return "Hiking"
        case .yoga: return "Yoga"
        case .traditionalStrengthTraining, .functionalStrengthTraining: return "Strength training"
        case .highIntensityIntervalTraining: return "HIIT"
        case .rowing: return "Rowing"
        case .crossCountrySkiing, .downhillSkiing: return "Skiing"
        case .coreTraining: return "Core training"
        case .pilates: return "Pilates"
        default: return "Workout"
        }
    }
    #endif
}
