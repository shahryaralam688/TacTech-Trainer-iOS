import ActivityKit
import Foundation

/// Manages the TacTech Lock Screen & Dynamic Island workout Live Activity.
@MainActor
final class WorkoutLiveActivityManager {
    static let shared = WorkoutLiveActivityManager()

    /// Direct async handler registered by `GuidedWorkoutFlow` so `LiveActivityIntent.perform()`
    /// can execute and await both workout state transitions and `activity.update(...)` while locked.
    var actionHandler: ((LiveActivityWorkoutCommand) async -> Void)?

    private init() {}

    func performAction(_ command: LiveActivityWorkoutCommand) async {
        await actionHandler?(command)
    }

    func startOrUpdate(
        workoutName: String,
        startedAt: Date,
        exerciseName: String,
        setLabel: String,
        exerciseIndex: Int,
        totalExercises: Int,
        isResting: Bool,
        restEndDate: Date?
    ) {
        Task {
            await startOrUpdateAsync(
                workoutName: workoutName,
                startedAt: startedAt,
                exerciseName: exerciseName,
                setLabel: setLabel,
                exerciseIndex: exerciseIndex,
                totalExercises: totalExercises,
                isResting: isResting,
                restEndDate: restEndDate
            )
        }
    }

    func startOrUpdateAsync(
        workoutName: String,
        startedAt: Date,
        exerciseName: String,
        setLabel: String,
        exerciseIndex: Int,
        totalExercises: Int,
        isResting: Bool,
        restEndDate: Date?
    ) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        let state = WorkoutActivityAttributes.ContentState(
            exerciseName: exerciseName,
            setLabel: setLabel,
            exerciseIndex: max(1, exerciseIndex),
            totalExercises: max(1, totalExercises),
            isResting: isResting,
            restEndDate: isResting ? restEndDate : nil
        )
        let content = ActivityContent(state: state, staleDate: isResting ? restEndDate : nil)

        if let existing = Activity<WorkoutActivityAttributes>.activities.first(where: { $0.activityState == .active }) {
            await existing.update(content)
            return
        }

        // Clear any stale leftover activities before requesting a new one.
        let staleActivities = Activity<WorkoutActivityAttributes>.activities
        for activity in staleActivities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }

        let attributes = WorkoutActivityAttributes(
            workoutName: workoutName,
            startedAt: startedAt
        )
        do {
            _ = try Activity<WorkoutActivityAttributes>.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
        } catch {
            #if DEBUG
            print("[LiveActivity] Failed to start workout Live Activity: \(error)")
            #endif
        }
    }

    func end() {
        let activities = Activity<WorkoutActivityAttributes>.activities
        guard !activities.isEmpty else { return }
        Task {
            for activity in activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
