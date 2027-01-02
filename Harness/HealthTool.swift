import Foundation

/// Read-only Apple Health summary tool (`health_summary`). Off the network,
/// bounded in days and output length, opt-in via Customize toggle, plain chats only.
public enum HealthTool {
    public static let name = "health_summary"
    public static let minDays = 1
    public static let maxDays = 14
    public static let defaultDays = 7
    public static let maxWorkouts = 10
    public static let maxOutputCharacters = 3_000
    /// Sleep that ends at or after this hour counts towards the next day.
    public static let sleepDayStartHour = 18

    public static let tool = #"{"type":"function","function":{"name":"health_summary","description":"Read a summary of the user's recent Apple Health data on this device: daily steps, active calories, sleep hours, and recent workouts. Optional days (1 to 14, default 7). Read-only.","parameters":{"type":"object","properties":{"days":{"type":"integer","minimum":1,"maximum":14}},"required":[]}}}"#

    public struct DaySummary: Equatable, Sendable {
        public let date: String
        public let steps: Int?
        public let activeCalories: Int?
        public let sleepHours: Double?

        public init(date: String, steps: Int? = nil, activeCalories: Int? = nil, sleepHours: Double? = nil) {
            self.date = date
            self.steps = steps
            self.activeCalories = activeCalories
            self.sleepHours = sleepHours
        }
    }

    public struct WorkoutSummary: Equatable, Sendable {
        public let date: String
        public let activity: String
        public let minutes: Int
        public let calories: Int?

        public init(date: String, activity: String, minutes: Int, calories: Int? = nil) {
            self.date = date
            self.activity = activity
            self.minutes = minutes
            self.calories = calories
        }
    }

    public struct Summary: Equatable, Sendable {
        public let days: Int
        public let daily: [DaySummary]
        public let workouts: [WorkoutSummary]

        public init(days: Int, daily: [DaySummary] = [], workouts: [WorkoutSummary] = []) {
            self.days = days
            self.daily = daily
            self.workouts = workouts
        }
    }

    public enum Problem: LocalizedError, Equatable {
        case badArguments
        case invalidDays

        public var errorDescription: String? {
            switch self {
            case .badArguments: return "Invalid tool call: health_summary accepts only optional days (1 to 14)."
            case .invalidDays: return "Invalid tool call: days must be a whole number from \(HealthTool.minDays) to \(HealthTool.maxDays)."
            }
        }
    }

    public static func days(_ arguments: [String: String]) throws -> Int {
        guard Set(arguments.keys).isSubset(of: ["days"]) else { throw Problem.badArguments }
        guard let raw = arguments["days"]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return defaultDays
        }
        guard let value = Int(raw), (minDays...maxDays).contains(value) else { throw Problem.invalidDays }
        return value
    }

    /// Hours asleep per day (`yyyy-MM-dd`) from raw Apple Health sleep samples.
    /// An iPhone, a Watch and a sleep app can each record the same night, so
    /// overlapping time counts once. A night belongs to the day it ends: sleep
    /// from 18:00 on goes to the next day, also when it is stored in pieces.
    public static func sleepHoursByDay(_ samples: [DateInterval], calendar: Calendar = .current) -> [String: Double] {
        var merged: [DateInterval] = []
        for sample in samples.sorted(by: { $0.start < $1.start }) where sample.duration > 0 && sample.duration <= 86_400 {
            if let last = merged.last, sample.start <= last.end {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, sample.end))
            } else {
                merged.append(sample)
            }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        var hours: [String: Double] = [:]
        for interval in merged {
            var day = calendar.startOfDay(for: interval.end)
            if calendar.component(.hour, from: interval.end) >= sleepDayStartHour {
                day = calendar.date(byAdding: .day, value: 1, to: day) ?? day
            }
            hours[formatter.string(from: day), default: 0] += interval.duration / 3600
        }
        return hours
    }

    public static func format(_ summary: Summary) -> String {
        let nonEmptyDays = summary.daily.filter {
            ($0.steps ?? 0) > 0 || ($0.activeCalories ?? 0) > 0 || ($0.sleepHours ?? 0) > 0
        }
        if nonEmptyDays.isEmpty && summary.workouts.isEmpty {
            return "No Apple Health activity, sleep, or workout data found for the last \(summary.days) day\(summary.days == 1 ? "" : "s"). (If you denied permission, enable Health access for Keel Mobile in iOS Settings → Health → Data Access & Devices.)"
        }

        var lines = ["Apple Health summary (last \(summary.days) day\(summary.days == 1 ? "" : "s"), read-only on this device):"]

        let stepDays = nonEmptyDays.compactMap(\.steps).filter { $0 > 0 }
        if !stepDays.isEmpty {
            let total = stepDays.reduce(0, +)
            let avg = total / stepDays.count
            lines.append("Steps: \(total) total (avg \(avg)/day across \(stepDays.count) day\(stepDays.count == 1 ? "" : "s"))")
        }
        let sleepDays = nonEmptyDays.compactMap(\.sleepHours).filter { $0 > 0 }
        if !sleepDays.isEmpty {
            let avg = sleepDays.reduce(0, +) / Double(sleepDays.count)
            lines.append(String(format: "Sleep: avg %.1f h/night across %d night%@", locale: Locale(identifier: "en_US_POSIX"), avg, sleepDays.count, sleepDays.count == 1 ? "" : "s"))
        }

        if !nonEmptyDays.isEmpty {
            lines.append("Daily:")
            for day in nonEmptyDays {
                var parts: [String] = []
                if let steps = day.steps, steps > 0 { parts.append("\(steps) steps") }
                if let kcal = day.activeCalories, kcal > 0 { parts.append("\(kcal) kcal") }
                if let sleep = day.sleepHours, sleep > 0 {
                    parts.append(String(format: "%.1fh sleep", locale: Locale(identifier: "en_US_POSIX"), sleep))
                }
                lines.append("- \(day.date): " + parts.joined(separator: ", "))
            }
        }

        if !summary.workouts.isEmpty {
            lines.append("Workouts:")
            for workout in summary.workouts.prefix(maxWorkouts) {
                var row = "- \(workout.date): \(workout.activity), \(workout.minutes) min"
                if let kcal = workout.calories, kcal > 0 { row += ", \(kcal) kcal" }
                lines.append(row)
            }
        }

        let text = lines.joined(separator: "\n")
        return text.count > maxOutputCharacters ? String(text.prefix(maxOutputCharacters - 20)) + "\n… (output truncated)" : text
    }
}
