import SwiftUI

/// Trainer view of one trainee's coach meal plan for a day: slots logged, logged vs planned macros, change / unassign.
struct TraineeMealAdherenceCard: View {
    @Environment(AppStore.self) private var store
    let traineeId: String
    var date: Date = Date()

    @State private var adherence: MealPlanAdherenceResponse?
    @State private var loaded = false
    @State private var showPicker = false
    @State private var confirmUnassign = false
    @State private var working = false
    @State private var errorText: String?
    @State private var previewPhoto: PhotoPreview?

    private struct PhotoPreview: Identifiable {
        let id = UUID()
        let url: String
    }

    private let green = Color(red: 21 / 255, green: 128 / 255, blue: 61 / 255)
    private let greenTint = Color(red: 220 / 255, green: 252 / 255, blue: 231 / 255)
    private let accent = Color(red: 194 / 255, green: 65 / 255, blue: 12 / 255)

    private var loadKey: String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(traineeId)-\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)-\(store.meals.count)"
    }

    var body: some View {
        Group {
            if loaded {
                if let plan = adherence?.plan, let adherence {
                    planCard(plan, adherence)
                } else {
                    emptyPrompt
                }
            }
        }
        .task(id: loadKey) { await load() }
        .sheet(isPresented: $showPicker) {
            TraineeMealPlanPickerSheet(traineeId: traineeId) {
                Task { await load() }
            }
            .ttModalSheetPresentation()
        }
        .fullScreenCover(item: $previewPhoto) { preview in
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                TTMealPhoto(urlString: preview.url, full: true)
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(Text("Meal photo"))
                TTSheetCloseButton { previewPhoto = nil }
                    .padding(16)
            }
        }
        .confirmationDialog("Unassign this meal plan?", isPresented: $confirmUnassign, titleVisibility: .visible) {
            Button("Unassign", role: .destructive) { unassign() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The trainee will no longer see it.")
        }
    }

    private func load() async {
        do {
            adherence = try await store.mealPlanAdherence(traineeId: traineeId, date: date)
            loaded = true
        } catch {
            // Keep what is shown; before the first answer, show nothing (no layout jump from an error row).
            if adherence == nil { loaded = false }
        }
    }

    // MARK: No plan

    private var emptyPrompt: some View {
        HStack(spacing: 10) {
            Image(systemName: "fork.knife.circle").font(.system(size: 18)).foregroundStyle(TTColor.inkMuted).accessibilityHidden(true)
            Text("No meal plan assigned")
                .font(TTFont.workSans(14, weight: .medium)).foregroundStyle(TTColor.inkMuted)
            Spacer(minLength: 8)
            Button { showPicker = true } label: {
                Text("Assign plan")
                    .font(TTFont.workSans(13, weight: .semibold)).foregroundStyle(accent)
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background(TTColor.actionOrange.opacity(0.12)).clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: Plan

    private func planCard(_ plan: MealPlanDetail, _ a: MealPlanResponseAlias) -> some View {
        let slots = plan.slots.sorted { $0.sortOrder < $1.sortOrder }.filter { !$0.items.isEmpty }
        let done = slots.filter { a.completedSlotIds.contains($0.id) }.count
        let kcalTarget = plan.targetKcal ?? 0
        let progress = kcalTarget > 0 ? min(1, Double(a.loggedKcal) / Double(kcalTarget)) : 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: plan.title).font(TTFont.workSans(16, weight: .bold)).foregroundStyle(TTColor.ink).lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Text("\(done)/\(slots.count) slots logged")
                    .font(TTFont.workSans(12, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(done == slots.count && !slots.isEmpty ? green : accent)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(done == slots.count && !slots.isEmpty ? greenTint : TTColor.actionOrange.opacity(0.12))
                    .clipShape(Capsule())
            }
            MealGoalBadge(goal: plan.goal)

            // Planned vs eaten.
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: loggedLine(plan, a))
                    .font(TTFont.workSans(13, weight: .semibold)).monospacedDigit().foregroundStyle(TTColor.ink)
                if kcalTarget > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color(white: 0.9))
                            Capsule().fill(TTColor.actionOrange).frame(width: geo.size.width * progress)
                        }
                    }
                    .frame(height: 6)
                    .accessibilityHidden(true)
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(spacing: 0) {
                ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                    let isDone = a.completedSlotIds.contains(slot.id)
                    let log = a.slotLogs?.first { $0.slotId == slot.id }
                    HStack(spacing: 10) {
                        Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(isDone ? green : Color(white: 0.7))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(verbatim: slot.title).font(TTFont.workSans(14, weight: .medium)).foregroundStyle(isDone ? TTColor.ink : TTColor.inkMuted)
                                if let time = slot.scheduledTime, !time.isEmpty, log == nil {
                                    Text(verbatim: time).font(TTFont.workSans(12, weight: .regular)).monospacedDigit().foregroundStyle(TTColor.inkMuted)
                                }
                            }
                            if let log {
                                HStack(spacing: 6) {
                                    HStack(spacing: 4) {
                                        Image(systemName: log.matchStatus.symbol).font(.system(size: 10, weight: .bold))
                                        Text(verbatim: log.matchStatus.title).font(TTFont.workSans(11, weight: .semibold))
                                    }
                                    .foregroundStyle(log.matchStatus.foreground)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(log.matchStatus.background).clipShape(Capsule())
                                    Text(verbatim: "\(log.loggedKcal) / \(log.plannedKcal) kcal")
                                        .font(TTFont.workSans(12, weight: .medium)).monospacedDigit().foregroundStyle(TTColor.inkMuted)
                                }
                            }
                        }
                        Spacer(minLength: 6)
                        if let url = log?.photoUrl, !url.isEmpty {
                            Button { previewPhoto = PhotoPreview(url: url) } label: {
                                TTMealPhoto(urlString: url)
                                    .frame(width: 36, height: 36)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(String(format: String(localized: "View photo of %@"), slot.title)))
                        }
                    }
                    .frame(minHeight: 40)
                    .accessibilityElement(children: .contain)
                    .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Color(white: 0.92)).frame(height: 1) } }
                }
            }

            if let errorText { Text(verbatim: errorText).font(TTFont.body(13)).foregroundStyle(Color.red) }

            HStack(spacing: 10) {
                actionButton("Change plan", tint: TTColor.ink) { showPicker = true }
                actionButton("Unassign", tint: Color.red) { confirmUnassign = true }
            }
        }
        .padding(14)
        .background(TTColor.subtleCard)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func loggedLine(_ plan: MealPlanDetail, _ a: MealPlanResponseAlias) -> String {
        func part(_ logged: Double, _ target: Double?, _ label: String) -> String {
            let l = Int(logged.rounded())
            if let target, target > 0 { return "\(label) \(l)/\(Int(target.rounded()))g" }
            return "\(label) \(l)g"
        }
        let kcal = (plan.targetKcal ?? 0) > 0 ? "\(a.loggedKcal.formatted()) / \((plan.targetKcal ?? 0).formatted()) kcal" : "\(a.loggedKcal.formatted()) kcal"
        return "\(String(localized: "Logged")) \(kcal) · \(part(a.loggedProteinG, plan.targetProteinG, "P"))"
    }

    private func actionButton(_ title: LocalizedStringKey, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(TTFont.workSans(14, weight: .semibold)).foregroundStyle(tint)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.white).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(working)
    }

    private func unassign() {
        guard let plan = adherence?.plan else { return }
        working = true; errorText = nil
        Task {
            do {
                try await store.unassignMealPlan(planId: plan.id, traineeId: traineeId)
                working = false
                await load()
            } catch {
                working = false
                errorText = error.localizedDescription
            }
        }
    }
}

private typealias MealPlanResponseAlias = MealPlanAdherenceResponse

// MARK: - Pick a plan for this trainee

/// The trainer's plans; tapping one assigns it to the trainee (start today).
struct TraineeMealPlanPickerSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let traineeId: String
    let onAssigned: () -> Void

    @State private var syncTargets = false
    @State private var busyId: String?
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Choose a meal plan").font(TTFont.workSans(20, weight: .bold)).foregroundStyle(TTColor.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                TTSheetCloseButton { dismiss() }
            }
            .padding(.horizontal, 18).padding(.top, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: $syncTargets) {
                        Text("Also update trainee's daily calorie goal")
                            .font(TTFont.workSans(15, weight: .medium)).foregroundStyle(TTColor.ink)
                    }
                    .tint(TTColor.actionOrange)
                    .frame(minHeight: 44)
                    if let errorText { Text(verbatim: errorText).font(TTFont.body(13)).foregroundStyle(Color.red) }
                    if store.trainerMealPlans.filter({ !$0.isArchived }).isEmpty {
                        Text("You have no meal plans yet. Create one in Plans → Nutrition.")
                            .font(TTFont.body(14)).foregroundStyle(TTColor.inkMuted).padding(.vertical, 20)
                    }
                    ForEach(store.trainerMealPlans.filter { !$0.isArchived }) { plan in
                        Button { assign(plan) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: plan.title).font(TTFont.workSans(15, weight: .semibold)).foregroundStyle(TTColor.ink)
                                    if (plan.targetKcal ?? 0) > 0 {
                                        Text(verbatim: plan.macros.summaryLine)
                                            .font(TTFont.workSans(12, weight: .regular)).monospacedDigit().foregroundStyle(TTColor.inkMuted)
                                    }
                                }
                                Spacer()
                                if busyId == plan.id { ProgressView() }
                            }
                            .padding(.horizontal, 14).frame(minHeight: 56)
                            .background(TTColor.subtleCard).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(busyId != nil)
                    }
                }
                .padding(18)
            }
        }
        .background(Color.white.ignoresSafeArea())
        .task { await store.loadTrainerMealPlans() }
    }

    private func assign(_ plan: MealPlanSummary) {
        guard busyId == nil else { return }
        busyId = plan.id; errorText = nil
        Task {
            do {
                try await store.assignMealPlan(planId: plan.id, traineeId: traineeId, startDate: Date(), notes: nil, syncMacroTargets: syncTargets)
                busyId = nil
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onAssigned()
                dismiss()
            } catch {
                busyId = nil
                errorText = error.localizedDescription
            }
        }
    }
}
