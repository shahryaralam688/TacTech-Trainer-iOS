//
//  TacTechWidgetsLiveActivity.swift
//  TacTechWidgets
//
//  Created by Shahryar Alam on 01/12/2026.
//

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct TacTechWidgetsLiveActivity: Widget {
    private let bgCharcoal = Color(red: 20 / 255, green: 20 / 255, blue: 22 / 255)
    private let tacTechOrange = Color(red: 249 / 255, green: 115 / 255, blue: 22 / 255)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            lockScreenBanner(context: context)
                .activityBackgroundTint(bgCharcoal)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(tacTechOrange.opacity(0.2))
                                .frame(width: 28, height: 28)
                            Image(systemName: context.state.isResting ? "timer" : "figure.strengthtraining.traditional")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(tacTechOrange)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(context.attributes.workoutName) · \(context.state.exerciseIndex)/\(context.state.totalExercises)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1)
                            Text(context.state.isResting ? "Rest" : context.state.exerciseName)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                    }
                }

                DynamicIslandExpandedRegion(.trailing) {
                    liveTimerView(context: context, font: .system(.title3, design: .rounded).weight(.bold))
                        .multilineTextAlignment(.trailing)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(context.state.isResting ? "Next: \(context.state.exerciseName)" : context.state.setLabel)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.75))
                                    .lineLimit(1)
                                progressBar(fraction: progressFraction(for: context))
                            }
                            interactiveActionPill(isResting: context.state.isResting, compact: true)
                        }
                    }
                    .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: context.state.isResting ? "timer" : "figure.strengthtraining.traditional")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(tacTechOrange)
            } compactTrailing: {
                liveTimerView(context: context, font: .caption2.weight(.bold))
                    .frame(maxWidth: 52, alignment: .trailing)
            } minimal: {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(tacTechOrange)
            }
            .keylineTint(tacTechOrange)
        }
    }

    // MARK: - Lock Screen Banner

    private func lockScreenBanner(context: ActivityViewContext<WorkoutActivityAttributes>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(tacTechOrange.opacity(0.2))
                        .frame(width: 40, height: 40)
                    Image(systemName: context.state.isResting ? "timer" : "figure.strengthtraining.traditional")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(tacTechOrange)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(context.attributes.workoutName)
                            .lineLimit(1)
                        Text("·")
                        Text("\(context.state.exerciseIndex)/\(context.state.totalExercises)")
                            .monospacedDigit()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.58))

                    Text(context.state.isResting ? "Rest" : context.state.exerciseName)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    let subtitle = context.state.isResting
                        ? "Next: \(context.state.exerciseName)"
                        : context.state.setLabel
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                liveTimerView(context: context, font: .system(.title2, design: .rounded).weight(.bold))
                    .multilineTextAlignment(.trailing)
            }

            HStack(spacing: 12) {
                progressBar(fraction: progressFraction(for: context))
                interactiveActionPill(isResting: context.state.isResting, compact: false)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    // MARK: - Interactive Action Pill (LiveActivityIntent)

    @ViewBuilder
    private func interactiveActionPill(isResting: Bool, compact: Bool) -> some View {
        if isResting {
            Button(intent: SkipWorkoutRestIntent()) {
                HStack(spacing: 5) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: compact ? 10 : 11, weight: .bold))
                    Text("Skip Rest")
                        .font(.system(size: compact ? 12 : 13, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, compact ? 11 : 16)
                .padding(.vertical, compact ? 6 : 10)
                .frame(minHeight: compact ? nil : 38)
                .background(Color.white.opacity(0.16), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
        } else {
            Button(intent: CompleteWorkoutSetIntent()) {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark")
                        .font(.system(size: compact ? 10 : 11, weight: .bold))
                    Text("Complete Set")
                        .font(.system(size: compact ? 12 : 13, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, compact ? 11 : 16)
                .padding(.vertical, compact ? 6 : 10)
                .frame(minHeight: compact ? nil : 38)
                .background(tacTechOrange, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
        }
    }

    // MARK: - Helpers

    @ViewBuilder
    private func liveTimerView(
        context: ActivityViewContext<WorkoutActivityAttributes>,
        font: Font
    ) -> some View {
        if context.state.isResting,
           let end = context.state.restEndDate,
           end > Date() {
            Text(timerInterval: Date()...end, countsDown: true)
                .font(font)
                .monospacedDigit()
                .foregroundStyle(tacTechOrange)
        } else {
            Text(context.attributes.startedAt, style: .timer)
                .font(font)
                .monospacedDigit()
                .foregroundStyle(.white)
        }
    }

    private func progressFraction(for context: ActivityViewContext<WorkoutActivityAttributes>) -> CGFloat {
        let total = max(context.state.totalExercises, 1)
        let current = min(max(context.state.exerciseIndex, 1), total)
        return CGFloat(current) / CGFloat(total)
    }

    private func progressBar(fraction: CGFloat) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.16))
                    .frame(height: 4)
                Capsule()
                    .fill(tacTechOrange)
                    .frame(width: max(4, geo.size.width * fraction), height: 4)
            }
        }
        .frame(height: 4)
    }
}

#Preview("Notification", as: .content, using: WorkoutActivityAttributes(workoutName: "Push Day", startedAt: .now)) {
    TacTechWidgetsLiveActivity()
} contentStates: {
    WorkoutActivityAttributes.ContentState(
        exerciseName: "Barbell Bench Press",
        setLabel: "Set 2 of 4 · 10 reps",
        exerciseIndex: 2,
        totalExercises: 6,
        isResting: false,
        restEndDate: nil
    )
    WorkoutActivityAttributes.ContentState(
        exerciseName: "Incline Dumbbell Press",
        setLabel: "Set 1 of 3 · 12 reps",
        exerciseIndex: 3,
        totalExercises: 6,
        isResting: true,
        restEndDate: .now.addingTimeInterval(75)
    )
}
