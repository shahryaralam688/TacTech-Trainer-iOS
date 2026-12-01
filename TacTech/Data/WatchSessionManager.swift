import Foundation
import Observation
import WatchConnectivity

enum WatchWorkoutCommand: String {
    case startWorkout
    case completeSet
    case skipRest
    case endWorkout
}

extension Notification.Name {
    static let watchWorkoutCommand = Notification.Name("tactech.watchWorkoutCommand")
    static let watchCompletedWorkoutLog = Notification.Name("tactech.watchCompletedWorkoutLog")
}

/// Two-way WatchConnectivity bridge between TacTech iOS and TacTechWatch Watch App.
@Observable
final class WatchSessionManager: NSObject, WCSessionDelegate {
    static let shared = WatchSessionManager()

    var activeWorkoutOnWatch: Bool = false

    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var latestContext: [String: Any] = [:]
    @ObservationIgnored private let processedSessionsKey = "tactech.watch.processedSessionIds"

    private override init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        if session.activationState != .activated {
            session.activate()
        }
    }

    // MARK: - Idempotency

    func isCompletedSessionProcessed(_ sessionId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let stored = UserDefaults.standard.stringArray(forKey: processedSessionsKey) ?? []
        return stored.contains(sessionId)
    }

    func markCompletedSessionProcessed(_ sessionId: String) {
        lock.lock()
        defer { lock.unlock() }
        var stored = UserDefaults.standard.stringArray(forKey: processedSessionsKey) ?? []
        guard !stored.contains(sessionId) else { return }
        stored.append(sessionId)
        if stored.count > 200 {
            stored = Array(stored.suffix(200))
        }
        UserDefaults.standard.set(stored, forKey: processedSessionsKey)
    }

    // MARK: - Outbound Sync (iPhone -> Watch)

    /// Encodes and syncs today's full workout plan payload so Watch can run standalone even when iPhone is locked.
    func sendTodayPlanPayload(_ payload: WatchTodayPlanPayload) {
        guard let encoded = try? JSONEncoder().encode(payload) else { return }
        mergeAndSend(["todayPlanData": encoded])
    }

    /// Merges today's scheduled workout preview into the synced Watch context.
    func sendTodayWorkoutPreview(
        name: String,
        exerciseCount: Int,
        durationMinutes: Int,
        isInProgress: Bool = false,
        isDoneToday: Bool = false
    ) {
        let updates: [String: Any] = [
            "todayWorkoutName": name,
            "todayExerciseCount": exerciseCount,
            "todayDurationMinutes": durationMinutes,
            "isInProgress": isInProgress,
            "isDoneToday": isDoneToday
        ]
        mergeAndSend(updates)
    }

    /// Merges full live workout state (active exercise, set metrics, progress, rest countdown) into the synced Watch context.
    func sendLiveWorkoutState(
        isActive: Bool,
        workoutName: String,
        startTime: Date?,
        currentExercise: String,
        currentSetLabel: String,
        isResting: Bool,
        restEndTime: Date?,
        reps: Int = 0,
        weightKg: Double = 0,
        setNumber: Int = 1,
        totalSets: Int = 1,
        overallProgress: Double = 0,
        restTotalSeconds: Int = 0,
        ctaLabel: String = "Complete Set"
    ) {
        let updates: [String: Any] = [
            "isWorkoutActive": isActive,
            "workoutName": workoutName,
            "startTime": startTime?.timeIntervalSince1970 ?? 0,
            "currentExercise": currentExercise,
            "currentSetLabel": currentSetLabel,
            "isResting": isResting,
            "restEndTime": restEndTime?.timeIntervalSince1970 ?? 0,
            "reps": reps,
            "weightKg": weightKg,
            "setNumber": setNumber,
            "totalSets": totalSets,
            "overallProgress": overallProgress,
            "restTotalSeconds": restTotalSeconds,
            "ctaLabel": ctaLabel
        ]
        mergeAndSend(updates)
    }

    /// Convenience helper for basic start/stop sync.
    func sendWorkoutState(isActive: Bool, workoutName: String, startTime: Date?) {
        sendLiveWorkoutState(
            isActive: isActive,
            workoutName: workoutName,
            startTime: startTime,
            currentExercise: "",
            currentSetLabel: "",
            isResting: false,
            restEndTime: nil
        )
    }

    private func mergeAndSend(_ updates: [String: Any]) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.delegate == nil {
            session.delegate = self
        }
        if session.activationState != .activated {
            session.activate()
        }

        lock.lock()
        for (key, value) in updates {
            latestContext[key] = value
        }
        let payload = latestContext
        lock.unlock()

        // Background & reopen sync.
        try? session.updateApplicationContext(payload)

        // Instant live delivery when Watch is reachable.
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    // MARK: - Inbound Sync (Watch -> iPhone)

    private func handleIncomingMessage(_ message: [String: Any]) {
        if let activeOnWatch = message["activeOnWatch"] as? Bool {
            DispatchQueue.main.async {
                self.activeWorkoutOnWatch = activeOnWatch
            }
        }

        if let data = message["completedLogData"] as? Data,
           let log = try? JSONDecoder().decode(WatchCompletedWorkoutLog.self, from: data) {
            if !isCompletedSessionProcessed(log.sessionId) {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .watchCompletedWorkoutLog, object: log)
                }
            }
        }

        if let raw = message["command"] as? String,
           let command = WatchWorkoutCommand(rawValue: raw) {
            if let ts = message["ts"] as? TimeInterval, Date().timeIntervalSince1970 - ts > 15 {
                return
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .watchWorkoutCommand, object: command)
            }
        }
    }

    // MARK: - WCSessionDelegate (iOS)

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        let cached = session.receivedApplicationContext
        if !cached.isEmpty {
            handleIncomingMessage(cached)
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handleIncomingMessage(applicationContext)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handleIncomingMessage(message)
    }

    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        handleIncomingMessage(message)
        replyHandler(["ok": true])
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        handleIncomingMessage(userInfo)
    }
}
