import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// Two-way WatchConnectivity manager + Standalone Locked-Phone Workout Runner for TacTechWatch Watch App.
@Observable
final class WatchSessionManager: NSObject, WCSessionDelegate {
    static let shared = WatchSessionManager()

    // MARK: - Today Preview & Cached Full Plan

    var todayWorkoutName = ""
    var todayExerciseCount = 0
    var todayDurationMinutes = 0
    var isWorkoutInProgress = false
    var isWorkoutDoneToday = false
    var todayPlan: WatchTodayPlanPayload? = nil

    // MARK: - iPhone-Mirrored Live Workout State

    var isWorkoutActive = false
    var workoutName = ""
    var startTime: Date? = nil
    var currentExercise = ""
    var currentSetLabel = ""
    var isResting = false
    var restEndTime: Date? = nil

    var reps = 0
    var weightKg: Double = 0
    var setNumber = 1
    var totalSets = 1
    var overallProgress: Double = 0
    var restTotalSeconds = 60
    var ctaLabel = "Complete Set"

    // MARK: - Standalone Locked-Phone Runner State

    var isStandaloneActive = false
    var standaloneSessionId = ""
    var standaloneStartedAt: Date? = nil
    var standaloneExerciseIndex = 0
    var standaloneSetNumber = 1
    var standaloneSetStartedAt: Date? = nil
    var standaloneIsResting = false
    var standaloneRestEndTime: Date? = nil
    var standaloneRestTotalSeconds = 60
    var standaloneRestStartedAt: Date? = nil
    var recordedSets: [WatchCompletedSet] = []

    // MARK: - Session & UI Status

    var isReachable = false
    var isSendingCommand = false
    var statusMessage: String? = nil

    @ObservationIgnored private var statusClearWorkItem: DispatchWorkItem?
    @ObservationIgnored private var commandDebounceWorkItem: DispatchWorkItem?
    @ObservationIgnored private let cachedPlanKey = "tactech.watch.cachedTodayPlan"

    private override init() {
        super.init()
        loadCachedTodayPlan()
    }

    // MARK: - Unified Computed Properties for UI

    var isAnyWorkoutActive: Bool { isStandaloneActive || isWorkoutActive }

    var hasCachedStandalonePlan: Bool {
        guard let plan = todayPlan else { return false }
        return !plan.planId.isEmpty && !plan.exercises.isEmpty
    }

    var currentStandaloneExercise: WatchExerciseItem? {
        guard let plan = todayPlan, plan.exercises.indices.contains(standaloneExerciseIndex) else { return nil }
        return plan.exercises[standaloneExerciseIndex]
    }

    var nextStandaloneExercise: WatchExerciseItem? {
        guard let plan = todayPlan, let current = currentStandaloneExercise else { return nil }
        if standaloneSetNumber < current.targetSets {
            return current
        }
        let nextIdx = standaloneExerciseIndex + 1
        return plan.exercises.indices.contains(nextIdx) ? plan.exercises[nextIdx] : nil
    }

    var isStandaloneLastSetOfExercise: Bool {
        guard let current = currentStandaloneExercise else { return true }
        return standaloneSetNumber >= current.targetSets
    }

    var isStandaloneLastExercise: Bool {
        guard let plan = todayPlan else { return true }
        return standaloneExerciseIndex >= plan.exercises.count - 1
    }

    var standaloneOverallProgress: Double {
        guard let plan = todayPlan else { return 0 }
        let total = plan.exercises.reduce(0) { $0 + max(1, $1.targetSets) }
        guard total > 0 else { return 0 }
        return min(1, Double(recordedSets.count) / Double(total))
    }

    var standaloneCTALabel: String {
        if !isStandaloneLastSetOfExercise {
            return "Complete Set \(standaloneSetNumber)"
        } else if !isStandaloneLastExercise {
            return "Next Exercise"
        } else {
            return "Finish Workout"
        }
    }

    var activeDisplayWorkoutName: String {
        if isStandaloneActive {
            return todayPlan?.title ?? todayWorkoutName
        }
        return workoutName
    }

    var activeDisplayStartTime: Date? {
        isStandaloneActive ? standaloneStartedAt : startTime
    }

    var activeDisplayIsResting: Bool {
        isStandaloneActive ? standaloneIsResting : isResting
    }

    var activeDisplayRestEndTime: Date? {
        isStandaloneActive ? standaloneRestEndTime : restEndTime
    }

    var activeDisplayRestTotalSeconds: Int {
        isStandaloneActive ? standaloneRestTotalSeconds : restTotalSeconds
    }

    var activeDisplayOverallProgress: Double {
        isStandaloneActive ? standaloneOverallProgress : overallProgress
    }

    var activeDisplayExerciseName: String {
        if isStandaloneActive {
            if standaloneIsResting {
                return nextStandaloneExercise?.name ?? currentStandaloneExercise?.name ?? activeDisplayWorkoutName
            }
            return currentStandaloneExercise?.name ?? activeDisplayWorkoutName
        }
        return currentExercise
    }

    var activeDisplayReps: Int {
        isStandaloneActive ? (currentStandaloneExercise?.targetReps ?? 0) : reps
    }

    var activeDisplayWeightKg: Double {
        if isStandaloneActive {
            guard let ex = currentStandaloneExercise, !ex.isCardio else { return 0 }
            return ex.targetWeightKg
        }
        return weightKg
    }

    var activeDisplaySetNumber: Int {
        isStandaloneActive ? standaloneSetNumber : setNumber
    }

    var activeDisplayTotalSets: Int {
        isStandaloneActive ? (currentStandaloneExercise?.targetSets ?? 1) : totalSets
    }

    var activeDisplayCTALabel: String {
        isStandaloneActive ? standaloneCTALabel : ctaLabel
    }

    // MARK: - Lifecycle & Caching

    func activate() {
        loadCachedTodayPlan()
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        if session.activationState != .activated {
            session.activate()
        }
        DispatchQueue.main.async {
            self.isReachable = session.isReachable
        }
        let cached = session.receivedApplicationContext
        if !cached.isEmpty {
            apply(payload: cached)
        }
    }

    private func loadCachedTodayPlan() {
        guard let data = UserDefaults.standard.data(forKey: cachedPlanKey),
              let plan = try? JSONDecoder().decode(WatchTodayPlanPayload.self, from: data) else { return }
        applyCachedPlan(plan)
    }

    private func saveCachedTodayPlan(_ plan: WatchTodayPlanPayload) {
        if let data = try? JSONEncoder().encode(plan) {
            UserDefaults.standard.set(data, forKey: cachedPlanKey)
        }
    }

    private func applyCachedPlan(_ plan: WatchTodayPlanPayload) {
        self.todayPlan = plan
        if !plan.title.isEmpty {
            self.todayWorkoutName = plan.title
            self.todayExerciseCount = plan.exercises.count
        }
        if !self.isStandaloneActive {
            self.isWorkoutDoneToday = plan.isDoneToday
        }
    }

    // MARK: - Standalone Locked-Phone Runner Actions

    func startStandaloneWorkout() {
        guard let plan = todayPlan, !plan.planId.isEmpty, !plan.exercises.isEmpty else {
            sendCommand("startWorkout")
            return
        }
        let now = Date()
        standaloneSessionId = UUID().uuidString
        standaloneStartedAt = now
        standaloneExerciseIndex = 0
        standaloneSetNumber = 1
        standaloneSetStartedAt = now
        standaloneIsResting = false
        standaloneRestEndTime = nil
        standaloneRestStartedAt = nil
        standaloneRestTotalSeconds = max(1, plan.exercises[0].restSeconds)
        recordedSets = []
        isStandaloneActive = true

        WKInterfaceDevice.current().play(.start)
        pushWatchContext(["activeOnWatch": true, "workoutName": plan.title])
    }

    func completeStandaloneSet() {
        guard isStandaloneActive,
              let plan = todayPlan,
              plan.exercises.indices.contains(standaloneExerciseIndex) else { return }

        let now = Date()
        let ex = plan.exercises[standaloneExerciseIndex]
        let activeSec = max(1, Int(now.timeIntervalSince(standaloneSetStartedAt ?? now)))

        recordedSets.append(
            WatchCompletedSet(
                exerciseId: ex.id,
                setNumber: standaloneSetNumber,
                reps: ex.targetReps,
                weightKg: ex.isCardio ? 0 : ex.targetWeightKg,
                activeSeconds: activeSec,
                restSeconds: 0
            )
        )

        WKInterfaceDevice.current().play(.click)

        if isStandaloneLastSetOfExercise && isStandaloneLastExercise {
            finishStandaloneWorkout(save: true)
            return
        }

        if ex.restSeconds > 0 {
            standaloneIsResting = true
            standaloneRestTotalSeconds = ex.restSeconds
            standaloneRestStartedAt = now
            standaloneRestEndTime = now.addingTimeInterval(TimeInterval(ex.restSeconds))
        } else {
            advanceStandaloneToNextSet()
        }
    }

    func skipOrFinishStandaloneRest(playClickHaptic: Bool = true) {
        guard isStandaloneActive, standaloneIsResting else { return }
        let actualRest = max(0, Int(Date().timeIntervalSince(standaloneRestStartedAt ?? Date())))
        if !recordedSets.isEmpty {
            recordedSets[recordedSets.count - 1].restSeconds = actualRest
        }
        if playClickHaptic {
            WKInterfaceDevice.current().play(.click)
        }
        advanceStandaloneToNextSet()
    }

    private func advanceStandaloneToNextSet() {
        guard let plan = todayPlan,
              plan.exercises.indices.contains(standaloneExerciseIndex) else {
            finishStandaloneWorkout(save: !recordedSets.isEmpty)
            return
        }
        let ex = plan.exercises[standaloneExerciseIndex]
        if standaloneSetNumber < ex.targetSets {
            standaloneSetNumber += 1
        } else if standaloneExerciseIndex + 1 < plan.exercises.count {
            standaloneExerciseIndex += 1
            standaloneSetNumber = 1
        } else {
            finishStandaloneWorkout(save: true)
            return
        }
        standaloneIsResting = false
        standaloneRestEndTime = nil
        standaloneRestStartedAt = nil
        standaloneSetStartedAt = Date()
    }

    func finishStandaloneWorkout(save: Bool) {
        guard isStandaloneActive else { return }

        let now = Date()
        let shouldSave = save && !recordedSets.isEmpty

        if shouldSave, var plan = todayPlan {
            let started = standaloneStartedAt ?? now
            let durationSec = max(1, Int(now.timeIntervalSince(started)))
            let log = WatchCompletedWorkoutLog(
                sessionId: standaloneSessionId,
                planId: plan.planId,
                dayId: plan.dayId,
                startedAt: started,
                completedAt: now,
                durationSeconds: durationSec,
                sets: recordedSets
            )

            isWorkoutDoneToday = true
            isWorkoutInProgress = false
            plan.isDoneToday = true
            todayPlan = plan
            saveCachedTodayPlan(plan)

            if let encoded = try? JSONEncoder().encode(log) {
                deliverCompletedLogToPhone(encoded)
            }
            WKInterfaceDevice.current().play(.success)
            showTransientStatus("Workout Saved")
        } else {
            WKInterfaceDevice.current().play(.stop)
        }

        isStandaloneActive = false
        standaloneIsResting = false
        standaloneRestEndTime = nil
        standaloneRestStartedAt = nil
        standaloneStartedAt = nil
        standaloneSetStartedAt = nil
        recordedSets = []

        pushWatchContext(["activeOnWatch": false, "workoutName": ""])
    }

    private func deliverCompletedLogToPhone(_ encodedLog: Data) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.activationState != .activated {
            session.delegate = self
            session.activate()
        }
        let payload: [String: Any] = [
            "completedLogData": encodedLog,
            "activeOnWatch": false
        ]
        // Guaranteed background delivery even while iPhone is locked.
        session.transferUserInfo(payload)
        // Instant delivery if iPhone is currently reachable.
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    private func pushWatchContext(_ updates: [String: Any]) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.activationState != .activated {
            session.delegate = self
            session.activate()
        }
        try? session.updateApplicationContext(updates)
        if session.isReachable {
            session.sendMessage(updates, replyHandler: nil, errorHandler: nil)
        }
    }

    // MARK: - iPhone-Mirrored Remote Commands

    func sendCommand(_ command: String) {
        guard !isSendingCommand else { return }
        guard WCSession.isSupported() else {
            showTransientStatus("Open TacTech on iPhone")
            return
        }
        let session = WCSession.default
        if session.activationState != .activated {
            session.delegate = self
            session.activate()
        }
        let payload: [String: Any] = [
            "command": command,
            "ts": Date().timeIntervalSince1970
        ]

        // Short 0.45s debounce to prevent accidental double taps during Bluetooth round-trip.
        DispatchQueue.main.async {
            self.commandDebounceWorkItem?.cancel()
            self.isSendingCommand = true
            let unlock = DispatchWorkItem { [weak self] in
                self?.isSendingCommand = false
            }
            self.commandDebounceWorkItem = unlock
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: unlock)
        }

        guard session.isReachable else {
            session.transferUserInfo(payload)
            WKInterfaceDevice.current().play(.retry)
            showTransientStatus("Open TacTech on iPhone")
            return
        }

        switch command {
        case "startWorkout":
            WKInterfaceDevice.current().play(.start)
        case "completeSet":
            WKInterfaceDevice.current().play(.success)
        case "endWorkout":
            WKInterfaceDevice.current().play(.stop)
        default:
            WKInterfaceDevice.current().play(.click)
        }

        session.sendMessage(
            payload,
            replyHandler: { _ in },
            errorHandler: { [weak self] _ in
                session.transferUserInfo(payload)
                self?.showTransientStatus("Open TacTech on iPhone")
            }
        )
    }

    private func showTransientStatus(_ message: String) {
        DispatchQueue.main.async {
            self.statusClearWorkItem?.cancel()
            self.statusMessage = message
            let work = DispatchWorkItem { [weak self] in
                self?.statusMessage = nil
            }
            self.statusClearWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
        }
    }

    // MARK: - Inbound Sync (iPhone -> Watch)

    private func apply(payload: [String: Any]) {
        DispatchQueue.main.async {
            if let planData = payload["todayPlanData"] as? Data,
               let decodedPlan = try? JSONDecoder().decode(WatchTodayPlanPayload.self, from: planData) {
                self.saveCachedTodayPlan(decodedPlan)
                self.applyCachedPlan(decodedPlan)
            }
            if let todayName = payload["todayWorkoutName"] as? String {
                self.todayWorkoutName = todayName
            }
            if let count = payload["todayExerciseCount"] as? Int {
                self.todayExerciseCount = count
            }
            if let duration = payload["todayDurationMinutes"] as? Int {
                self.todayDurationMinutes = duration
            }
            if let inProgress = payload["isInProgress"] as? Bool {
                self.isWorkoutInProgress = inProgress
            }
            if let doneToday = payload["isDoneToday"] as? Bool, !self.isStandaloneActive {
                self.isWorkoutDoneToday = doneToday
            }
            if let active = payload["isWorkoutActive"] as? Bool {
                self.isWorkoutActive = active
            }
            if let name = payload["workoutName"] as? String {
                self.workoutName = name
            }
            if let ts = payload["startTime"] as? TimeInterval {
                self.startTime = (self.isWorkoutActive && ts > 0) ? Date(timeIntervalSince1970: ts) : nil
            }
            if let exercise = payload["currentExercise"] as? String {
                self.currentExercise = exercise
            }
            if let setLabel = payload["currentSetLabel"] as? String {
                self.currentSetLabel = setLabel
            }
            if let resting = payload["isResting"] as? Bool {
                self.isResting = resting
            }
            if let restTs = payload["restEndTime"] as? TimeInterval {
                self.restEndTime = (self.isResting && restTs > 0) ? Date(timeIntervalSince1970: restTs) : nil
            }
            if let reps = payload["reps"] as? Int {
                self.reps = reps
            }
            if let weight = payload["weightKg"] as? Double {
                self.weightKg = weight
            }
            if let setNum = payload["setNumber"] as? Int {
                self.setNumber = max(1, setNum)
            }
            if let total = payload["totalSets"] as? Int {
                self.totalSets = max(1, total)
            }
            if let progress = payload["overallProgress"] as? Double {
                self.overallProgress = min(max(progress, 0), 1)
            }
            if let restTotal = payload["restTotalSeconds"] as? Int, restTotal > 0 {
                self.restTotalSeconds = restTotal
            }
            if let cta = payload["ctaLabel"] as? String, !cta.isEmpty {
                self.ctaLabel = cta
            }
            if !self.isWorkoutActive {
                self.startTime = nil
                self.isResting = false
                self.restEndTime = nil
            }
        }
    }

    // MARK: - WCSessionDelegate (watchOS)

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        DispatchQueue.main.async {
            self.isReachable = session.isReachable
        }
        let cached = session.receivedApplicationContext
        if !cached.isEmpty {
            apply(payload: cached)
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isReachable = session.isReachable
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        apply(payload: message)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        apply(payload: applicationContext)
    }
}
