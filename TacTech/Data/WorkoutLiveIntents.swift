import AppIntents
import Foundation

enum LiveActivityWorkoutCommand: String {
    case completeSet
    case skipRest
}

struct CompleteWorkoutSetIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Complete Set"
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult {
        await WorkoutLiveActivityManager.shared.performAction(.completeSet)
        return .result()
    }
}

struct SkipWorkoutRestIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Skip Rest"
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult {
        await WorkoutLiveActivityManager.shared.performAction(.skipRest)
        return .result()
    }
}
