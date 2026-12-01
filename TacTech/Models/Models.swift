import Foundation

enum UserRole: String, Codable, CaseIterable, Identifiable {
    case trainer
    case trainee

    var id: String { rawValue }

    var title: String {
        switch self {
        case .trainer: "Trainer"
        case .trainee: "Trainee"
        }
    }

    var subtitle: String {
        switch self {
        case .trainer: "Manage clients, assign plans, and review performance."
        case .trainee: "Follow your plan, train with form AI, and track nutrition."
        }
    }

    var icon: String {
        switch self {
        case .trainer: "figure.strengthtraining.traditional"
        case .trainee: "figure.run"
        }
    }

    var imageName: String {
        switch self {
        case .trainer: "RoleTrainer"
        case .trainee: "RoleTrainee"
        }
    }

    var headline: String {
        switch self {
        case .trainer: "Coach athletes"
        case .trainee: "Train with AI"
        }
    }

    var perks: [String] {
        switch self {
        case .trainer:
            ["Build workout plans", "Assign trainees", "Review form & progress"]
        case .trainee:
            ["Follow your program", "Form AI feedback", "Track nutrition"]
        }
    }

    var sandowIcon: SandowIcon {
        switch self {
        case .trainer: .whistle
        case .trainee: .stepSneaker
        }
    }
}

struct User: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var email: String
    var password: String
    var role: UserRole
    var createdAt: Date
    var avatarUrl: String? = nil
    var avatarAsset: String? = nil
}

struct TrainerProfile: Identifiable, Codable, Hashable {
    var id: String
    var userId: String
    var inviteCode: String
    var specialty: String
    var yearsExperience: Int
    var bio: String
    var gender: String? = nil
    var location: String? = nil
}

struct TraineeProfile: Identifiable, Codable, Hashable {
    var id: String
    var userId: String
    var trainerId: String?
    var goal: String
    var heightCm: Int
    var weightKg: Double
    var dailyCalorieTarget: Int
    var gender: String? = nil
    var location: String? = nil
}

struct Form3DGuideStep: Codable, Equatable, Hashable {
    var focus: String?
    var title: String?
    var detail: String?
    var t: Double?
}

struct Form3DInfo: Codable, Equatable, Hashable {
    var enabled: Bool
    var clipId: String?
    var character: String?
    var animationUrl: String?
    var cues: [String]?
    var guide: [Form3DGuideStep]?

    init(
        enabled: Bool = false,
        clipId: String? = nil,
        character: String? = nil,
        animationUrl: String? = nil,
        cues: [String]? = nil,
        guide: [Form3DGuideStep]? = nil
    ) {
        self.enabled = enabled
        self.clipId = clipId
        self.character = character
        self.animationUrl = animationUrl
        self.cues = cues
        self.guide = guide
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        clipId = try c.decodeIfPresent(String.self, forKey: .clipId)
        character = try c.decodeIfPresent(String.self, forKey: .character)
        animationUrl = try c.decodeIfPresent(String.self, forKey: .animationUrl)
        cues = try c.decodeIfPresent([String].self, forKey: .cues)
        guide = try c.decodeIfPresent([Form3DGuideStep].self, forKey: .guide)
    }
}

struct Exercise: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var muscleGroup: String
    var equipment: String
    var difficulty: String
    var cues: [String]
    var icon: String
    /// Backend Form Studio 3D metadata. Missing → treat as disabled; use local fallback map for legacy clips.
    var form3d: Form3DInfo? = nil
}

enum Weekday: String, Codable, CaseIterable, Identifiable {
    case monday, tuesday, wednesday, thursday, friday, saturday, sunday

    var id: String { rawValue }

    var title: String { rawValue.capitalized }
    var short: String {
        switch self {
        case .monday: "Mon"
        case .tuesday: "Tue"
        case .wednesday: "Wed"
        case .thursday: "Thu"
        case .friday: "Fri"
        case .saturday: "Sat"
        case .sunday: "Sun"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        // Full names ("monday") and the three-letter forms AI-generated plans store ("Mon").
        var key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if key.hasSuffix(".") { key.removeLast() }
        switch key {
        case "monday", "mon": self = .monday
        case "tuesday", "tue", "tues": self = .tuesday
        case "wednesday", "wed": self = .wednesday
        case "thursday", "thu", "thur", "thurs": self = .thursday
        case "friday", "fri": self = .friday
        case "saturday", "sat": self = .saturday
        case "sunday", "sun": self = .sunday
        default:
            // TODO: this invents data — an unknown value silently becomes Monday. Weekday should become
            // optional or gain an `unknown` case so the UI can show a neutral placeholder instead.
            #if DEBUG
            if Weekday.reportedUnknown.insert(raw).inserted { print("Weekday: unknown value \"\(raw)\" decoded as monday") }
            #endif
            self = .monday
        }
    }

    #if DEBUG
    private static var reportedUnknown = Set<String>()
    #endif

    static func from(date: Date, calendar: Calendar = .current) -> Weekday {
        switch calendar.component(.weekday, from: date) {
        case 1: .sunday
        case 2: .monday
        case 3: .tuesday
        case 4: .wednesday
        case 5: .thursday
        case 6: .friday
        default: .saturday
        }
    }
}

struct PrescribedSet: Identifiable, Codable, Hashable {
    var id: String
    var setNumber: Int
    var reps: Int
    var weightKg: Double?
    var rpe: Double?
}

struct WorkoutExercise: Identifiable, Codable, Hashable {
    var id: String
    var exerciseId: String
    var sets: Int
    var reps: Int
    var restSeconds: Int
    var recommendedWeightKg: Double?
    var tempo: String?
    var rpe: Double?
    var notes: String?
    var side: String?
    var prescribedSets: [PrescribedSet]

    init(
        id: String,
        exerciseId: String,
        sets: Int,
        reps: Int,
        restSeconds: Int,
        recommendedWeightKg: Double? = nil,
        tempo: String? = nil,
        rpe: Double? = nil,
        notes: String? = nil,
        side: String? = nil,
        prescribedSets: [PrescribedSet] = []
    ) {
        self.id = id
        self.exerciseId = exerciseId
        self.sets = sets
        self.reps = reps
        self.restSeconds = restSeconds
        self.recommendedWeightKg = recommendedWeightKg
        self.tempo = tempo
        self.rpe = rpe
        self.notes = notes
        self.side = side
        self.prescribedSets = prescribedSets
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        exerciseId = try c.decode(String.self, forKey: .exerciseId)
        sets = try c.decode(Int.self, forKey: .sets)
        reps = try c.decode(Int.self, forKey: .reps)
        restSeconds = try c.decode(Int.self, forKey: .restSeconds)
        recommendedWeightKg = try c.decodeIfPresent(Double.self, forKey: .recommendedWeightKg)
        tempo = try c.decodeIfPresent(String.self, forKey: .tempo)
        rpe = try c.decodeIfPresent(Double.self, forKey: .rpe)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        side = try c.decodeIfPresent(String.self, forKey: .side)
        prescribedSets = try c.decodeIfPresent([PrescribedSet].self, forKey: .prescribedSets) ?? []
    }

    var workingSets: [PrescribedSet] {
        if !prescribedSets.isEmpty { return prescribedSets.sorted { $0.setNumber < $1.setNumber } }
        return (1...max(sets, 1)).map {
            PrescribedSet(id: "\(id)-\($0)", setNumber: $0, reps: reps, weightKg: recommendedWeightKg, rpe: rpe)
        }
    }

    var prescriptionLine: String {
        var parts = ["\(sets)×\(reps)"]
        let hasWeight = (recommendedWeightKg ?? 0) > 0
        if let kg = recommendedWeightKg, kg > 0 { parts.append("\(kg.cleanKg) kg") }
        parts.append("\(restSeconds)s rest")
        if hasWeight, let tempo, !tempo.isEmpty { parts.append("tempo \(tempo)") }
        return parts.joined(separator: " · ")
    }
}

struct PlanDay: Identifiable, Codable, Hashable {
    var id: String
    var weekday: Weekday
    var startTime: String?
    var title: String
    var focus: String
    var durationMinutes: Int
    var location: String?
    var warmup: String?
    var cooldown: String?
    var coachNotes: String?
    var exercises: [WorkoutExercise]

    var timeLabel: String {
        startTime?.clockDisplay ?? "Time TBD"
    }
}

struct WorkoutPlan: Identifiable, Codable, Hashable {
    var id: String
    var trainerId: String
    /// `"ai"` | `"trainer"` — who owns edit/delete. Missing → inferred from `trainerId`.
    var source: String?
    var title: String
    var focus: String
    var durationMinutes: Int
    var level: String
    var daysPerWeek: Int
    var exercises: [WorkoutExercise]
    var notes: String?
    var days: [PlanDay]

    init(
        id: String,
        trainerId: String,
        title: String,
        focus: String,
        durationMinutes: Int,
        level: String,
        daysPerWeek: Int,
        exercises: [WorkoutExercise],
        notes: String? = nil,
        days: [PlanDay] = [],
        source: String? = nil
    ) {
        self.id = id
        self.trainerId = trainerId
        self.source = source
        self.title = title
        self.focus = focus
        self.durationMinutes = durationMinutes
        self.level = level
        self.daysPerWeek = daysPerWeek
        self.exercises = exercises
        self.notes = notes
        self.days = days
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        // Solo AI plans may omit / null trainerId — keep decode resilient.
        trainerId = try c.decodeIfPresent(String.self, forKey: .trainerId) ?? ""
        source = try c.decodeIfPresent(String.self, forKey: .source)
        title = try c.decode(String.self, forKey: .title)
        focus = try c.decode(String.self, forKey: .focus)
        durationMinutes = try c.decode(Int.self, forKey: .durationMinutes)
        level = try c.decode(String.self, forKey: .level)
        daysPerWeek = try c.decode(Int.self, forKey: .daysPerWeek)
        exercises = try c.decodeIfPresent([WorkoutExercise].self, forKey: .exercises) ?? []
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        days = try c.decodeIfPresent([PlanDay].self, forKey: .days) ?? []
    }

    /// Normalized origin for UX locks: `"ai"` or `"trainer"`.
    var resolvedSource: String {
        if let source {
            let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmed == "ai" || trimmed == "trainer" { return trimmed }
        }
        return trainerId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "ai" : "trainer"
    }

    var isAISource: Bool { resolvedSource == "ai" }

    var scheduledDays: [PlanDay] {
        days.sorted { $0.weekday.sortIndex < $1.weekday.sortIndex }
    }

    func session(on date: Date) -> PlanDay? {
        let weekday = Weekday.from(date: date)
        return days.first { $0.weekday == weekday }
    }

    func nextSession(from date: Date = .now) -> PlanDay? {
        if let today = session(on: date) { return today }
        let start = Weekday.from(date: date).sortIndex
        return scheduledDays.min { lhs, rhs in
            let left = (lhs.weekday.sortIndex - start + 7) % 7
            let right = (rhs.weekday.sortIndex - start + 7) % 7
            return left < right
        }
    }

    var allExercises: [WorkoutExercise] {
        if !days.isEmpty { return days.flatMap(\.exercises) }
        return exercises
    }

    var scheduleLine: String {
        if scheduledDays.isEmpty { return "\(daysPerWeek)x / week" }
        return scheduledDays.map { "\($0.weekday.short) \($0.timeLabel)" }.joined(separator: " · ")
    }
}

extension Weekday {
    var sortIndex: Int {
        switch self {
        case .monday: 0
        case .tuesday: 1
        case .wednesday: 2
        case .thursday: 3
        case .friday: 4
        case .saturday: 5
        case .sunday: 6
        }
    }
}

extension String {
    var clockDisplay: String {
        let parts = split(separator: ":")
        guard parts.count >= 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return self }
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        let date = Calendar.current.date(from: components) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

extension Double {
    var cleanKg: String {
        truncatingRemainder(dividingBy: 1) == 0 ? String(Int(self)) : String(format: "%.1f", self)
    }
}

struct PlanAssignment: Identifiable, Codable, Hashable {
    var id: String
    var planId: String
    var traineeId: String
    var assignedAt: Date
}

/// Coach-facing follow status for a trainee on an assigned plan.
enum PlanFollowStatus: String, Hashable {
    case trainedToday
    case following
    case dueToday
    case behind
    case notStarted

    var title: String {
        switch self {
        case .trainedToday: "Trained today"
        case .following: "Following"
        case .dueToday: "Due today"
        case .behind: "Behind"
        case .notStarted: "Not started"
        }
    }
}

struct WorkoutSetLog: Identifiable, Codable, Hashable {
    var id: String
    var exerciseId: String
    var setNumber: Int
    var reps: Int
    var weightKg: Double
    /// Only present on live-session sets (`SessionSetOut.finished_at`); nil for sets of finished logs.
    var finishedAt: Date?
    /// Seconds the set took (set start → Done). Nil for older logs.
    var durationSeconds: Int?
    /// Seconds actually rested after this set (rest start → rest end / Skip). Nil for older logs and the last set.
    var restSeconds: Int?

    enum CodingKeys: String, CodingKey {
        case id, exerciseId, setNumber, reps, weightKg, finishedAt, durationSeconds, restSeconds
    }

    init(id: String, exerciseId: String, setNumber: Int, reps: Int, weightKg: Double, finishedAt: Date? = nil,
         durationSeconds: Int? = nil, restSeconds: Int? = nil) {
        self.durationSeconds = durationSeconds
        self.restSeconds = restSeconds
        self.id = id
        self.exerciseId = exerciseId
        self.setNumber = setNumber
        self.reps = reps
        self.weightKg = weightKg
        self.finishedAt = finishedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exerciseId = try c.decode(String.self, forKey: .exerciseId)
        setNumber = try c.decode(Int.self, forKey: .setNumber)
        reps = try c.decode(Int.self, forKey: .reps)
        weightKg = try c.decodeIfPresent(Double.self, forKey: .weightKg) ?? 0
        finishedAt = try c.decodeIfPresent(Date.self, forKey: .finishedAt)
        durationSeconds = try c.decodeIfPresent(Int.self, forKey: .durationSeconds)
        restSeconds = try c.decodeIfPresent(Int.self, forKey: .restSeconds)
        id = try c.decodeIfPresent(String.self, forKey: .id)
            ?? "\(exerciseId)-\(setNumber)-\(reps)-\(weightKg)"
    }
}

struct WorkoutLog: Identifiable, Codable, Hashable {
    var id: String
    var traineeId: String
    var planId: String
    var completedAt: Date
    var durationMinutes: Int
    var sets: [WorkoutSetLog]
    /// Optional, filled by newer backends / sessions. Older logs leave these nil.
    var planDayId: String?
    var sessionTitle: String?
    var durationSeconds: Int?
    var totalRestSeconds: Int?

    var setCount: Int { sets.count }

    /// Whole-session seconds: exact when known, otherwise the stored minutes.
    var totalSeconds: Int { durationSeconds ?? durationMinutes * 60 }

    /// Total rest: the session value, else the sum of per-set rests (nil when nothing was recorded).
    var restTotalSeconds: Int? {
        if let totalRestSeconds { return totalRestSeconds }
        let rests = sets.compactMap(\.restSeconds)
        return rests.isEmpty ? nil : rests.reduce(0, +)
    }

    /// Time under the bar: total minus rest (nil when rest is unknown).
    var activeSeconds: Int? {
        restTotalSeconds.map { max(0, totalSeconds - $0) }
    }

    /// "42m 15s" / "47s" / "1h 05m".
    static func formattedDuration(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s < 60 { return "\(s)s" }
        if s < 3600 {
            let m = s / 60, r = s % 60
            return r == 0 ? "\(m)m" : "\(m)m \(r)s"
        }
        return String(format: "%dh %02dm", s / 3600, (s % 3600) / 60)
    }

    /// Volume = Σ(weight × reps) across sets.
    var totalVolumeKg: Double {
        sets.reduce(0) { $0 + ($1.weightKg * Double($1.reps)) }
    }
}

/// Live coach analytics for one trainee (`GET /trainer/trainees/{id}/analytics`).
struct TraineeAnalytics: Codable, Hashable {
    var traineeId: String
    var periodDays: Int
    var sessionsCompleted: Int
    var totalDurationMinutes: Int
    var totalVolumeKg: Double
    var lastWorkoutAt: Date?
    var workoutsByDay: [TraineeAnalyticsDay]
    var topExercises: [TraineeAnalyticsExercise]
    var recentLogs: [WorkoutLog]

    enum CodingKeys: String, CodingKey {
        case traineeId, periodDays, sessionsCompleted, totalDurationMinutes
        case totalVolumeKg, lastWorkoutAt, workoutsByDay, topExercises, recentLogs
    }

    init(
        traineeId: String,
        periodDays: Int,
        sessionsCompleted: Int,
        totalDurationMinutes: Int,
        totalVolumeKg: Double,
        lastWorkoutAt: Date? = nil,
        workoutsByDay: [TraineeAnalyticsDay] = [],
        topExercises: [TraineeAnalyticsExercise] = [],
        recentLogs: [WorkoutLog] = []
    ) {
        self.traineeId = traineeId
        self.periodDays = periodDays
        self.sessionsCompleted = sessionsCompleted
        self.totalDurationMinutes = totalDurationMinutes
        self.totalVolumeKg = totalVolumeKg
        self.lastWorkoutAt = lastWorkoutAt
        self.workoutsByDay = workoutsByDay
        self.topExercises = topExercises
        self.recentLogs = recentLogs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        traineeId = try c.decode(String.self, forKey: .traineeId)
        periodDays = try c.decodeIfPresent(Int.self, forKey: .periodDays) ?? 30
        sessionsCompleted = try c.decodeIfPresent(Int.self, forKey: .sessionsCompleted) ?? 0
        totalDurationMinutes = try c.decodeIfPresent(Int.self, forKey: .totalDurationMinutes) ?? 0
        totalVolumeKg = try c.decodeIfPresent(Double.self, forKey: .totalVolumeKg) ?? 0
        lastWorkoutAt = try c.decodeIfPresent(Date.self, forKey: .lastWorkoutAt)
        workoutsByDay = try c.decodeIfPresent([TraineeAnalyticsDay].self, forKey: .workoutsByDay) ?? []
        topExercises = try c.decodeIfPresent([TraineeAnalyticsExercise].self, forKey: .topExercises) ?? []
        recentLogs = try c.decodeIfPresent([WorkoutLog].self, forKey: .recentLogs) ?? []
    }

    var hasSessions: Bool { sessionsCompleted > 0 || !recentLogs.isEmpty }
}

struct TraineeAnalyticsDay: Identifiable, Codable, Hashable {
    var date: Date
    var sessions: Int
    var durationMinutes: Int
    var volumeKg: Double

    var id: String { "\(date.timeIntervalSince1970)" }
}

struct TraineeAnalyticsExercise: Identifiable, Codable, Hashable {
    var exerciseId: String
    var sets: Int
    var reps: Int
    var volumeKg: Double

    var id: String { exerciseId }
}

struct MacroEstimate: Codable, Hashable {
    var calories: Int
    var protein: Double
    var carbs: Double
    var fat: Double
}

struct Meal: Identifiable, Codable, Hashable {
    var id: String
    var traineeId: String
    var name: String
    var eatenAt: Date
    var portionGrams: Double
    var macros: MacroEstimate
    var source: String
    var isEstimate: Bool
    /// Optional (older servers / old cached JSON omit them): breakfast, lunch, dinner, snack.
    var mealType: String? = nil
    var notes: String? = nil
    var photoUrl: String? = nil
    var aiStatus: String? = nil
    /// "eaten" (default when missing) or "planned" (later today).
    var status: String? = nil
    var loggedAt: Date? = nil
    /// "drink", "piece" or "plate" when known.
    var kind: String? = nil
    var detail: String? = nil
    /// The foods of a meal saved from the Meal Tray (nil for single-item entries and older meals).
    var items: [AnalyzedMealItem]? = nil
    /// Set when the meal was logged against a coach's meal plan slot.
    var mealPlanSlotId: String? = nil

    var isPlanned: Bool { status == "planned" }
}

struct TrainerFeedback: Identifiable, Codable, Hashable {
    var id: String
    var trainerId: String
    var traineeId: String
    var message: String
    var createdAt: Date
    var relatedExerciseId: String?
}

struct FormReport: Identifiable, Codable, Hashable {
    var id: String
    var traineeId: String
    var exerciseId: String
    var createdAt: Date
    var score: Int
    var cues: [String]
    var repCount: Int
}

// MARK: - Sandow Score (Profile chart)

enum SandowScorePeriod: String, Codable, CaseIterable, Identifiable {
    case week
    case month

    var id: String { rawValue }

    var menuTitle: String {
        switch self {
        case .week: "Weekly"
        case .month: "Monthly"
        }
    }

    var queryValue: String { rawValue }

    var dayCount: Int {
        switch self {
        case .week: 7
        case .month: 30
        }
    }
}

struct SandowScorePoint: Codable, Identifiable, Equatable, Hashable {
    var date: String
    var label: String
    var score: Int
    var views: Int?
    var impressions: Int?
    var contacts: Int?
    var workouts: Int?

    var id: String { date.isEmpty ? label : date }

    enum CodingKeys: String, CodingKey {
        case date, label, score, views, impressions, contacts, workouts
    }

    init(
        date: String,
        label: String,
        score: Int,
        views: Int? = nil,
        impressions: Int? = nil,
        contacts: Int? = nil,
        workouts: Int? = nil
    ) {
        self.date = date
        self.label = label
        self.score = score
        self.views = views
        self.impressions = impressions
        self.contacts = contacts
        self.workouts = workouts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = (try? c.decodeIfPresent(String.self, forKey: .date)) ?? ""
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? ""
        score = (try? c.decodeIfPresent(Int.self, forKey: .score)) ?? 0
        views = try? c.decodeIfPresent(Int.self, forKey: .views)
        impressions = try? c.decodeIfPresent(Int.self, forKey: .impressions)
        contacts = try? c.decodeIfPresent(Int.self, forKey: .contacts)
        workouts = try? c.decodeIfPresent(Int.self, forKey: .workouts)
    }
}

struct SandowScoreResponse: Codable, Equatable {
    var role: String
    var mode: String
    var period: String
    var title: String?
    var subtitle: String?
    var summaryScore: Int?
    var boostActive: Bool?
    var traineeCount: Int?
    var emptyCaption: String?
    var points: [SandowScorePoint]

    enum CodingKeys: String, CodingKey {
        case role, mode, period, title, subtitle, summaryScore
        case boostActive, traineeCount, emptyCaption, points
    }

    init(
        role: String,
        mode: String,
        period: String,
        title: String? = nil,
        subtitle: String? = nil,
        summaryScore: Int? = nil,
        boostActive: Bool? = nil,
        traineeCount: Int? = nil,
        emptyCaption: String? = nil,
        points: [SandowScorePoint]
    ) {
        self.role = role
        self.mode = mode
        self.period = period
        self.title = title
        self.subtitle = subtitle
        self.summaryScore = summaryScore
        self.boostActive = boostActive
        self.traineeCount = traineeCount
        self.emptyCaption = emptyCaption
        self.points = points
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = (try? c.decodeIfPresent(String.self, forKey: .role)) ?? ""
        mode = (try? c.decodeIfPresent(String.self, forKey: .mode)) ?? ""
        period = (try? c.decodeIfPresent(String.self, forKey: .period)) ?? "week"
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        subtitle = try? c.decodeIfPresent(String.self, forKey: .subtitle)
        summaryScore = try? c.decodeIfPresent(Int.self, forKey: .summaryScore)
        boostActive = try? c.decodeIfPresent(Bool.self, forKey: .boostActive)
        traineeCount = try? c.decodeIfPresent(Int.self, forKey: .traineeCount)
        emptyCaption = try? c.decodeIfPresent(String.self, forKey: .emptyCaption)
        points = (try? c.decodeIfPresent([SandowScorePoint].self, forKey: .points)) ?? []
    }

    var resolvedTitle: String {
        let t = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if t.isEmpty || t.localizedCaseInsensitiveCompare("Sandow Score") == .orderedSame {
            return "TacTech Score"
        }
        return t
    }

    var resolvedSubtitle: String? {
        let s = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return s.isEmpty ? nil : s
    }

    var hasActivity: Bool {
        points.contains { $0.score > 0 }
    }
}

/// Trainer-saved (or plan-derived) prescription for a catalog exercise.
struct ExerciseTemplate: Identifiable, Codable, Hashable {
    var id: String
    var exerciseId: String
    var trainerId: String
    var name: String
    var sets: Int
    var reps: Int
    var restSeconds: Int
    var weightKg: Double
    var tempo: String
    var rpe: Double
    var howTo: String
    var side: String
    var setRows: [ExerciseTemplateSet]
    var updatedAt: Date

    var summary: String {
        let weight = weightKg.cleanKg
        return "\(sets)×\(reps) · \(weight) kg · \(restSeconds)s rest · RPE \(String(format: "%g", rpe))"
    }

    /// Dedupes equivalent prescriptions across saved templates and past plans.
    var fingerprint: String {
        let setsKey = setRows
            .sorted { $0.setNumber < $1.setNumber }
            .map { "\($0.setNumber):\($0.reps):\($0.weightKg)" }
            .joined(separator: "|")
        return "\(exerciseId)|\(sets)|\(reps)|\(restSeconds)|\(weightKg)|\(tempo)|\(rpe)|\(side)|\(setsKey)"
    }

    static func from(workoutExercise we: WorkoutExercise, trainerId: String, planTitle: String) -> ExerciseTemplate {
        let rows: [ExerciseTemplateSet]
        if we.prescribedSets.isEmpty {
            rows = (1...max(we.sets, 1)).map {
                ExerciseTemplateSet(
                    id: UUID().uuidString,
                    setNumber: $0,
                    reps: we.reps,
                    weightKg: we.recommendedWeightKg ?? 0
                )
            }
        } else {
            rows = we.prescribedSets.map {
                ExerciseTemplateSet(
                    id: $0.id,
                    setNumber: $0.setNumber,
                    reps: $0.reps,
                    weightKg: $0.weightKg ?? we.recommendedWeightKg ?? 0
                )
            }
        }
        return ExerciseTemplate(
            id: UUID().uuidString,
            exerciseId: we.exerciseId,
            trainerId: trainerId,
            name: "From \(planTitle)",
            sets: we.sets,
            reps: we.reps,
            restSeconds: we.restSeconds,
            weightKg: we.recommendedWeightKg ?? rows.last?.weightKg ?? 0,
            tempo: we.tempo ?? "3-1-1-0",
            rpe: we.rpe ?? 7.5,
            howTo: we.notes ?? "",
            side: we.side ?? "Both",
            setRows: rows,
            updatedAt: .now
        )
    }

    static func starter(for exercise: Exercise, trainerId: String) -> ExerciseTemplate {
        let (sets, reps, weight, rpe): (Int, Int, Double, Double) = {
            switch exercise.difficulty.lowercased() {
            case "beginner": return (3, 12, 20, 6.5)
            case "advanced": return (5, 5, 60, 8.5)
            default: return (4, 8, 40, 7.5)
            }
        }()
        let rows = (1...sets).map {
            ExerciseTemplateSet(id: UUID().uuidString, setNumber: $0, reps: reps, weightKg: weight)
        }
        return ExerciseTemplate(
            id: UUID().uuidString,
            exerciseId: exercise.id,
            trainerId: trainerId,
            name: "\(exercise.difficulty) starter",
            sets: sets,
            reps: reps,
            restSeconds: 90,
            weightKg: weight,
            tempo: "3-1-1-0",
            rpe: rpe,
            howTo: exercise.cues.joined(separator: " "),
            side: "Both",
            setRows: rows,
            updatedAt: .now
        )
    }
}

struct ExerciseTemplateSet: Identifiable, Codable, Hashable {
    var id: String
    var setNumber: Int
    var reps: Int
    var weightKg: Double
}

struct Session: Codable, Hashable {
    var userId: String
    var role: UserRole
}

struct FoodKnowledge: Hashable {
    var name: String
    var keywords: [String]
    var per100g: MacroEstimate
}
