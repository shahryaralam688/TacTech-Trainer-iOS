import ActivityKit
import Foundation

struct WorkoutActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var exerciseName: String
        var setLabel: String
        var exerciseIndex: Int
        var totalExercises: Int
        var isResting: Bool
        var restEndDate: Date?
    }

    var workoutName: String
    var startedAt: Date
}
