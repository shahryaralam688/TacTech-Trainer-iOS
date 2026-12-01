import Foundation

struct WatchExerciseItem: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var isCardio: Bool
    var targetSets: Int
    var targetReps: Int
    var targetWeightKg: Double
    var restSeconds: Int
}

struct WatchTodayPlanPayload: Codable, Equatable, Sendable {
    var planId: String
    var dayId: String
    var title: String
    var isDoneToday: Bool
    var exercises: [WatchExerciseItem]
}

struct WatchCompletedSet: Codable, Equatable, Sendable {
    var exerciseId: String
    var setNumber: Int
    var reps: Int
    var weightKg: Double
    var activeSeconds: Int
    var restSeconds: Int
}

struct WatchCompletedWorkoutLog: Codable, Equatable, Sendable {
    var sessionId: String
    var planId: String
    var dayId: String
    var startedAt: Date
    var completedAt: Date
    var durationSeconds: Int
    var sets: [WatchCompletedSet]
}
