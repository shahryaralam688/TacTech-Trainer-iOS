//
//  ContentView.swift
//  TacTechWatch Watch App
//
//  Created by Shahryar Alam on 01/12/2026.
//

import SwiftUI
import WatchKit

struct ContentView: View {
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @State private var watchSession = WatchSessionManager.shared
    @State private var activePage = 1
    @State private var showEndConfirm = false
    @State private var restZeroHapticFiredFor: Date?

    private let accentOrange = Color(red: 249 / 255, green: 115 / 255, blue: 22 / 255)
    private let restBlue = Color(red: 56 / 255, green: 189 / 255, blue: 248 / 255)
    private let doneGreen = Color(red: 34 / 255, green: 197 / 255, blue: 94 / 255)

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Group {
                    if watchSession.isAnyWorkoutActive {
                        activeWorkoutTabView
                    } else {
                        idleView
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let status = watchSession.statusMessage, !isLuminanceReduced {
                    Text(status)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.88), in: Capsule())
                        .padding(.bottom, 4)
                        .transition(.opacity)
                }
            }
            .containerBackground(ambientTintGradient, for: .navigation)
            .animation(.easeInOut(duration: 0.2), value: watchSession.statusMessage)
            .onChange(of: watchSession.isAnyWorkoutActive) { _, active in
                if active {
                    activePage = 1
                }
            }
            .alert("End Workout?", isPresented: $showEndConfirm) {
                if watchSession.isStandaloneActive {
                    if !watchSession.recordedSets.isEmpty {
                        Button("Save & Finish") {
                            watchSession.finishStandaloneWorkout(save: true)
                        }
                    }
                    Button("Discard", role: .destructive) {
                        watchSession.finishStandaloneWorkout(save: false)
                    }
                    Button("Cancel", role: .cancel) {}
                } else {
                    Button("End Workout", role: .destructive) {
                        watchSession.sendCommand("endWorkout")
                    }
                    Button("Cancel", role: .cancel) {}
                }
            } message: {
                if watchSession.isStandaloneActive {
                    Text(watchSession.recordedSets.isEmpty
                         ? "No sets completed yet."
                         : "Saved workouts sync automatically to your iPhone.")
                } else {
                    Text("Completed sets stay saved on your iPhone.")
                }
            }
        }
    }

    private var ambientTintGradient: some ShapeStyle {
        let tint: Color = {
            if isLuminanceReduced { return .clear }
            if watchSession.isAnyWorkoutActive {
                return watchSession.activeDisplayIsResting ? restBlue.opacity(0.28) : accentOrange.opacity(0.26)
            }
            if watchSession.isWorkoutDoneToday && !watchSession.isWorkoutInProgress {
                return doneGreen.opacity(0.24)
            }
            if !watchSession.todayWorkoutName.isEmpty {
                return accentOrange.opacity(0.18)
            }
            return .clear
        }()
        return LinearGradient(
            colors: [tint, Color.black],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    // MARK: - Idle 3-State Screen

    @ViewBuilder
    private var idleView: some View {
        if watchSession.isWorkoutDoneToday && !watchSession.isWorkoutInProgress {
            VStack(spacing: 8) {
                Spacer(minLength: 2)

                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(doneGreen)
                    Text("Done Today")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(doneGreen)
                }

                if !watchSession.todayWorkoutName.isEmpty {
                    Text(watchSession.todayWorkoutName)
                        .font(.headline.weight(.bold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }

                Spacer(minLength: 4)

                if !isLuminanceReduced {
                    Button {
                        if watchSession.hasCachedStandalonePlan {
                            watchSession.startStandaloneWorkout()
                        } else {
                            watchSession.sendCommand("startWorkout")
                        }
                    } label: {
                        Text("Train Again")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.white.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(watchSession.isSendingCommand)
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 4)
        } else if !watchSession.todayWorkoutName.isEmpty {
            VStack(spacing: 6) {
                Spacer(minLength: 2)

                Text(watchSession.isWorkoutInProgress ? "IN PROGRESS" : "TODAY")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(accentOrange)
                    .tracking(0.8)

                Text(watchSession.todayWorkoutName)
                    .font(.headline.weight(.bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)

                if watchSession.todayExerciseCount > 0 || watchSession.todayDurationMinutes > 0 {
                    Text("\(watchSession.todayExerciseCount) exercises · \(watchSession.todayDurationMinutes) min")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Spacer(minLength: 4)

                if !isLuminanceReduced {
                    Button {
                        if !watchSession.isWorkoutInProgress && watchSession.hasCachedStandalonePlan {
                            watchSession.startStandaloneWorkout()
                        } else {
                            watchSession.sendCommand("startWorkout")
                        }
                    } label: {
                        Text(watchSession.isWorkoutInProgress ? "Continue Workout" : "Start Workout")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(accentOrange, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(watchSession.isSendingCommand)
                    .opacity(watchSession.isSendingCommand ? 0.65 : 1)
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 4)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("No Workout Today")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 6)
        }
    }

    // MARK: - Active Workout 2-Page TabView

    private var activeWorkoutTabView: some View {
        TabView(selection: $activePage) {
            controlsPage
                .tag(0)

            activeWorkoutMainPage
                .tag(1)
        }
        .tabViewStyle(.page)
    }

    // MARK: Page 0 — Dedicated Controls

    private var controlsPage: some View {
        VStack(spacing: 10) {
            if !watchSession.activeDisplayWorkoutName.isEmpty {
                Text(watchSession.activeDisplayWorkoutName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Button {
                showEndConfirm = true
            } label: {
                VStack(spacing: 5) {
                    Image(systemName: "xmark")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.red)
                        .frame(width: 54, height: 54)
                        .background(Color.red.opacity(0.2), in: Circle())
                    Text("End Workout")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.red)
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 5) {
                Circle()
                    .fill(watchSession.isStandaloneActive ? doneGreen : (watchSession.isReachable ? doneGreen : accentOrange))
                    .frame(width: 6, height: 6)
                Text(watchSession.isStandaloneActive
                     ? (watchSession.isReachable ? "Watch · Syncs Live" : "Watch Offline Mode")
                     : (watchSession.isReachable ? "iPhone Connected" : "Open iPhone"))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.08), in: Capsule())
        }
        .padding(.horizontal, 6)
    }

    // MARK: Page 1 — Active Set / Rest

    private var activeWorkoutMainPage: some View {
        VStack(spacing: 6) {
            // Top bar: slim 3pt progress bar + elapsed timer + Exercise X/Y
            VStack(spacing: 4) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(isLuminanceReduced ? 0.1 : 0.18))
                            .frame(height: 3)
                        Capsule()
                            .fill(isLuminanceReduced ? Color.white.opacity(0.45) : accentOrange)
                            .frame(width: geo.size.width * watchSession.activeDisplayOverallProgress, height: 3)
                            .animation(.easeInOut(duration: 0.35), value: watchSession.activeDisplayOverallProgress)
                    }
                }
                .frame(height: 3)

                HStack {
                    TimelineView(.periodic(from: .now, by: isLuminanceReduced ? 15 : 1)) { context in
                        let elapsed = max(0, Int(context.date.timeIntervalSince(watchSession.activeDisplayStartTime ?? context.date)))
                        HStack(spacing: 5) {
                            Circle()
                                .fill(isLuminanceReduced ? Color.white.opacity(0.4) : doneGreen)
                                .frame(width: 6, height: 6)
                            Text(formattedDuration(elapsed))
                                .font(.caption2.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(isLuminanceReduced ? .secondary : doneGreen)
                        }
                    }

                    if watchSession.isStandaloneActive, let count = watchSession.todayPlan?.exercises.count, count > 0 {
                        Spacer(minLength: 4)
                        Text("\(watchSession.standaloneExerciseIndex + 1)/\(count)")
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if watchSession.activeDisplayIsResting {
                restContent
            } else {
                workingSetContent
            }
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 2)
    }

    private var workingSetContent: some View {
        VStack(spacing: 4) {
            Spacer(minLength: 2)

            Text(watchSession.activeDisplayExerciseName.isEmpty ? "Workout" : watchSession.activeDisplayExerciseName)
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)

            if watchSession.activeDisplayReps > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(watchSession.activeDisplayReps) reps")
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                    if watchSession.activeDisplayWeightKg > 0 {
                        Text("\(formattedWeight(watchSession.activeDisplayWeightKg)) kg")
                            .font(.system(.title3, design: .rounded).weight(.bold))
                            .foregroundStyle(isLuminanceReduced ? .secondary : accentOrange)
                            .monospacedDigit()
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)

                Text("Set \(watchSession.activeDisplaySetNumber) of \(watchSession.activeDisplayTotalSets)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            } else if !watchSession.currentSetLabel.isEmpty {
                Text(watchSession.currentSetLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 4)

            if !isLuminanceReduced {
                Button {
                    if watchSession.isStandaloneActive {
                        watchSession.completeStandaloneSet()
                    } else {
                        watchSession.sendCommand("completeSet")
                    }
                } label: {
                    Text(watchSession.activeDisplayCTALabel)
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(accentOrange, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!watchSession.isStandaloneActive && watchSession.isSendingCommand)
                .opacity((!watchSession.isStandaloneActive && watchSession.isSendingCommand) ? 0.65 : 1)
            }
        }
    }

    private var restContent: some View {
        VStack(spacing: 4) {
            Spacer(minLength: 2)

            TimelineView(.periodic(from: .now, by: isLuminanceReduced ? 5 : 1)) { context in
                let end = watchSession.activeDisplayRestEndTime ?? context.date
                let remaining = max(0, Int(end.timeIntervalSince(context.date).rounded(.up)))
                let total = max(1, watchSession.activeDisplayRestTotalSeconds)
                let progress = min(max(Double(remaining) / Double(total), 0), 1)

                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.14), lineWidth: 5)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(
                            isLuminanceReduced ? Color.white.opacity(0.45) : restBlue,
                            style: StrokeStyle(lineWidth: 5, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.9), value: progress)

                    VStack(spacing: 0) {
                        Text("REST")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                            .tracking(0.8)
                        Text(formattedDuration(remaining))
                            .font(.system(.title3, design: .rounded).weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(isLuminanceReduced ? .white : restBlue)
                    }
                }
                .frame(width: 78, height: 78)
                .onChange(of: remaining) { oldVal, newVal in
                    if oldVal > 0 && newVal == 0, let restEnd = watchSession.activeDisplayRestEndTime, restZeroHapticFiredFor != restEnd {
                        restZeroHapticFiredFor = restEnd
                        WKInterfaceDevice.current().play(.notification)
                        if watchSession.isStandaloneActive {
                            watchSession.skipOrFinishStandaloneRest(playClickHaptic: false)
                        }
                    }
                }
            }

            if !watchSession.activeDisplayExerciseName.isEmpty {
                Text("Next: \(watchSession.activeDisplayExerciseName)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 2)

            if !isLuminanceReduced {
                Button {
                    if watchSession.isStandaloneActive {
                        watchSession.skipOrFinishStandaloneRest()
                    } else {
                        watchSession.sendCommand("skipRest")
                    }
                } label: {
                    Text("Skip Rest")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(accentOrange, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!watchSession.isStandaloneActive && watchSession.isSendingCommand)
                .opacity((!watchSession.isStandaloneActive && watchSession.isSendingCommand) ? 0.65 : 1)
            }
        }
    }

    private func formattedWeight(_ kg: Double) -> String {
        if kg.truncatingRemainder(dividingBy: 1) == 0 {
            return String(Int(kg))
        }
        return String(format: "%.1f", kg)
    }

    private func formattedDuration(_ totalSeconds: Int) -> String {
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

#Preview {
    ContentView()
}
