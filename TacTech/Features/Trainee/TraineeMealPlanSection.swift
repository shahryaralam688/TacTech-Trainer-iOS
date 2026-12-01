import SwiftUI

/// "Coach's Plan" on Nutrition Today: the plan the coach assigned, a 1-tap supplements checklist and the planned meal slots.
/// Renders nothing when no plan is assigned.
struct TraineeMealPlanSection: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Today's eaten meals that were logged against a plan slot, by slot id.
    var loggedMealsBySlotId: [String: Meal] = [:]
    /// Tapping a meal slot: pending (nil) opens the pre-filled tray, logged opens it in edit mode.
    var onSelectSlot: (MealPlanSlot, Meal?) -> Void = { _, _ in }
    /// Inside the Add food sheet's "Coach's Plan" tab: just the meal slots and the supplement pills, no card chrome.
    var embedded = false

    @State private var notesOpen = false
    /// "All N supplements logged" starts collapsed; this opens the list again.
    @State private var supplementsOpen = false
    @State private var busyId: String?
    @State private var errorText: String?

    private let accent = Color(red: 194 / 255, green: 65 / 255, blue: 12 / 255)
    private let green = Color(red: 21 / 255, green: 128 / 255, blue: 61 / 255)
    private let greenTint = Color(red: 220 / 255, green: 252 / 255, blue: 231 / 255)

    var body: some View {
        if let plan = store.activeTraineeMealPlan?.plan {
            if embedded { embeddedList(plan) } else { card(plan) }
        } else {
            EmptyView()
        }
    }

    private func embeddedList(_ plan: MealPlanDetail) -> some View {
        let slots = plan.slots.sorted { $0.sortOrder < $1.sortOrder }
        let mealSlots = slots.filter { $0.type != .supplements && !$0.items.isEmpty }
        let supplements = slots.filter { $0.type == .supplements }.flatMap { slot in slot.items.map { (slot, $0) } }
        return VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                ForEach(Array(mealSlots.enumerated()), id: \.element.id) { index, slot in
                    embeddedSlotRow(slot, first: index == 0)
                }
            }
            if !supplements.isEmpty {
                supplementsChecklist(supplements)
                    .padding(.top, 6)
            }
            if let errorText {
                Text(verbatim: errorText).font(TTFont.body(13)).foregroundStyle(NutStyle.danger)
            }
        }
        .padding(.top, 4)
    }

    // MARK: Embedded (Add food sheet) rows: same rhythm as My Foods / Recent

    private func slotTint(_ type: MealSlotType) -> (symbol: String, fg: Color, bg: Color) {
        switch type {
        case .breakfast: return ("sunrise.fill", Color(red: 180 / 255, green: 83 / 255, blue: 9 / 255), Color(red: 254 / 255, green: 243 / 255, blue: 199 / 255))
        case .lunch: return ("sun.max.fill", Color(red: 194 / 255, green: 65 / 255, blue: 12 / 255), Color(red: 255 / 255, green: 237 / 255, blue: 213 / 255))
        case .preWorkout, .postWorkout: return ("bolt.fill", Color(red: 67 / 255, green: 56 / 255, blue: 202 / 255), Color(red: 224 / 255, green: 231 / 255, blue: 255 / 255))
        case .dinner: return ("moon.stars.fill", Color(red: 126 / 255, green: 34 / 255, blue: 206 / 255), Color(red: 243 / 255, green: 232 / 255, blue: 255 / 255))
        default: return ("fork.knife", Color(white: 0.35), Color(white: 0.93))
        }
    }

    private func embeddedSlotRow(_ slot: MealPlanSlot, first: Bool, detailed: Bool = false) -> some View {
        let items = slot.items.sorted { $0.sortOrder < $1.sortOrder }
        let logged = loggedMealsBySlotId[slot.id]
        let loggedElsewhere = logged == nil && store.isPlanEntryLogged(slot.id)
        let done = logged != nil || loggedElsewhere
        let tint = slotTint(slot.type)
        let summary = items.map(\.name).joined(separator: " · ")
        let swap = items.compactMap { $0.swapNote }.first { !$0.isEmpty }
        let timing = items.compactMap { $0.timingNote }.first { !$0.isEmpty }
        return Button {
            onSelectSlot(slot, logged)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tint.symbol)
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(tint.fg)
                    .frame(width: 38, height: 38)
                    .background(tint.bg)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(verbatim: slot.title).font(TTFont.workSans(15, weight: .semibold)).foregroundStyle(TTColor.ink).lineLimit(1)
                        if let time = slot.scheduledTime, !time.isEmpty {
                            Text(verbatim: time).font(TTFont.workSans(12, weight: .medium)).monospacedDigit().foregroundStyle(TTColor.inkMuted)
                        }
                    }
                    Text(verbatim: summary)
                        .font(TTFont.workSans(13, weight: .regular))
                        .foregroundStyle(detailed ? TTColor.ink.opacity(0.8) : TTColor.inkMuted)
                        .lineLimit(detailed ? 2 : 1).truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                    if detailed, let swap {
                        Text(verbatim: "⇄ \(swap)").font(TTFont.workSans(12, weight: .regular)).foregroundStyle(TTColor.inkMuted).lineLimit(1)
                    } else if detailed, let timing {
                        HStack(spacing: 4) {
                            Image(systemName: "clock").font(.system(size: 10, weight: .medium))
                            Text(verbatim: timing).lineLimit(1)
                        }
                        .font(TTFont.workSans(12, weight: .regular)).foregroundStyle(TTColor.inkMuted)
                    }
                    if let logged {
                        let status = MealPlanMatchStatus.evaluate(
                            loggedKcal: logged.macros.calories, loggedProtein: logged.macros.protein,
                            plannedKcal: slot.plannedKcal, plannedProtein: slot.plannedProtein
                        )
                        HStack(spacing: 6) {
                            HStack(spacing: 4) {
                                Image(systemName: status.symbol).font(.system(size: 10, weight: .bold))
                                Text(verbatim: status.title).font(TTFont.workSans(11, weight: .semibold))
                            }
                            .foregroundStyle(status.foreground)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(status.background).clipShape(Capsule())
                            Text(verbatim: "\(logged.macros.calories) kcal")
                                .font(TTFont.workSans(12, weight: .medium)).monospacedDigit().foregroundStyle(TTColor.inkMuted)
                        }
                    } else if loggedElsewhere {
                        Text("Logged").font(TTFont.workSans(12, weight: .medium)).foregroundStyle(green)
                    } else {
                        Text(verbatim: "\(slot.plannedKcal) kcal · P \(Int(slot.plannedProtein.rounded()))g")
                            .font(TTFont.workSans(12, weight: .medium)).monospacedDigit().foregroundStyle(TTColor.inkMuted)
                    }
                }
                Spacer(minLength: 4)

                if done {
                    HStack(spacing: 6) {
                        if detailed, let url = logged?.photoUrl, !url.isEmpty {
                            TTMealPhoto(urlString: url)
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(green)
                        if !loggedElsewhere {
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(NutStyle.mute)
                        }
                    }
                    .accessibilityHidden(true)
                } else {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .bold)).foregroundStyle(TTColor.actionOrange)
                        .frame(width: 36, height: 36)
                        .background(TTColor.actionOrange.opacity(0.14))
                        .clipShape(Circle())
                        .frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(loggedElsewhere)
        .overlay(alignment: .top) { if !first { Rectangle().fill(NutStyle.line).frame(height: 1) } }
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(done ? "Logged" : "Not logged"))
        .accessibilityHint(Text(logged == nil ? "Opens this meal to log it" : "Opens this meal to edit it"))
    }

    /// Full-width checklist; once everything is logged it folds into one calm summary row.
    private func supplementsChecklist(_ supplements: [(MealPlanSlot, MealPlanItem)], taken: Bool = false) -> some View {
        let loggedCount = supplements.filter { store.isPlanSupplementLogged($0.1, in: $0.0) }.count
        let allDone = loggedCount == supplements.count
        let collapsed = allDone && !supplementsOpen
        return VStack(alignment: .leading, spacing: 8) {
            Text("Daily supplements")
                .font(TTFont.workSans(14, weight: .semibold)).foregroundStyle(TTColor.ink)
            VStack(spacing: 0) {
                if collapsed {
                    Button {
                        if reduceMotion { supplementsOpen = true } else { withAnimation(.easeInOut(duration: 0.2)) { supplementsOpen = true } }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(green)
                                .accessibilityHidden(true)
                            Group {
                                if taken { Text("All \(supplements.count) supplements taken") } else { Text("All \(supplements.count) supplements logged") }
                            }
                            .font(TTFont.workSans(14, weight: .semibold)).foregroundStyle(green)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold)).foregroundStyle(green)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 14).frame(minHeight: 48)
                        .background(greenTint)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text("Shows the supplements"))
                } else {
                    ForEach(Array(supplements.enumerated()), id: \.element.1.id) { index, entry in
                        supplementRow(entry.1, in: entry.0)
                            .overlay(alignment: .top) { if index > 0 { Rectangle().fill(NutStyle.line).frame(height: 1).padding(.leading, 14) } }
                    }
                }
            }
            .background(collapsed ? Color.clear : NutStyle.field)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func supplementRow(_ item: MealPlanItem, in slot: MealPlanSlot) -> some View {
        let done = store.isPlanSupplementLogged(item, in: slot)
        let dose = "\(item.quantity.formatted(.number.precision(.fractionLength(0...1)))) \(item.unit)"
        return Button {
            guard !done else { return }
            logSupplement(item, slotId: slot.id)
        } label: {
            HStack(spacing: 10) {
                if busyId == item.id {
                    ProgressView().controlSize(.small).frame(width: 22, height: 22)
                } else {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(done ? green : Color(white: 0.7))
                        .frame(width: 22, height: 22)
                }
                Text(verbatim: item.name).font(TTFont.workSans(14, weight: .medium)).foregroundStyle(TTColor.ink).lineLimit(1)
                Spacer(minLength: 6)
                Text(verbatim: dose).font(TTFont.workSans(13, weight: .regular)).monospacedDigit().foregroundStyle(TTColor.inkMuted)
            }
            .padding(.horizontal, 14).frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busyId != nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(item.name), \(dose)"))
        .accessibilityValue(Text(done ? "Logged" : "Not logged"))
        .accessibilityHint(done ? Text(verbatim: "") : Text("Logs this supplement"))
    }

    private func card(_ plan: MealPlanDetail) -> some View {
        let slots = plan.slots.sorted { $0.sortOrder < $1.sortOrder }
        let supplementSlots = slots.filter { $0.type == .supplements }
        let mealSlots = slots.filter { $0.type != .supplements && !$0.items.isEmpty }
        let supplements = supplementSlots.flatMap { slot in slot.items.map { (slot, $0) } }
        let coachNotes = plan.coachNotes?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCoachNotes = !(coachNotes?.isEmpty ?? true)

        return VStack(alignment: .leading, spacing: 12) {
            // a) Compact Plan Header Strip (no heavy box)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: plan.title)
                        .font(TTFont.workSans(18, weight: .bold))
                        .foregroundStyle(TTColor.ink)
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    if hasCoachNotes {
                        Button {
                            if reduceMotion { notesOpen.toggle() } else { withAnimation(.easeInOut(duration: 0.2)) { notesOpen.toggle() } }
                        } label: {
                            HStack(spacing: 4) {
                                Text("Plan info")
                                    .font(TTFont.workSans(13, weight: .semibold))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .bold))
                                    .rotationEffect(.degrees(notesOpen ? 180 : 0))
                            }
                            .foregroundStyle(TTColor.inkMuted)
                            .padding(.vertical, 6)
                            .padding(.leading, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(Text(notesOpen ? "Expanded" : "Collapsed"))
                    }
                }

                HStack(spacing: 8) {
                    MealGoalBadge(goal: plan.goal)
                    HStack(spacing: 4) {
                        Image(systemName: "drop.fill").font(.system(size: 11, weight: .bold))
                        Text(verbatim: String(format: "%.1f L", plan.waterLiters))
                            .font(TTFont.workSans(12, weight: .semibold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(Color.blue.opacity(0.8))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.blue.opacity(0.1)).clipShape(Capsule())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(String(format: String(localized: "Water target %.1f liters"), plan.waterLiters)))
                }
            }
            .padding(.horizontal, 2)

            if notesOpen, let notes = coachNotes, !notes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "text.bubble")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(NutStyle.mute)
                            .accessibilityHidden(true)
                        Text("Coach’s note")
                            .font(TTFont.workSans(13, weight: .semibold))
                            .foregroundStyle(TTColor.ink)
                    }
                    Text(verbatim: notes)
                        .font(TTFont.body(14))
                        .foregroundStyle(TTColor.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(TTColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(TTColor.ink.opacity(0.06), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.035), radius: 6, y: 2)
                .transition(.opacity)
            }

            // b) Daily Supplements Card
            if !supplements.isEmpty {
                supplementsChecklist(supplements, taken: true)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(TTColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(TTColor.ink.opacity(0.06), lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.035), radius: 6, y: 2)
            }

            // c) Individual Meal Slot Cards
            if !mealSlots.isEmpty {
                VStack(spacing: 10) {
                    ForEach(mealSlots) { slot in
                        mealSlotCard(slot)
                    }
                }
            }

            if let errorText {
                Text(verbatim: errorText).font(TTFont.body(13)).foregroundStyle(NutStyle.danger)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 14)
    }

    private func mealSlotCard(_ slot: MealPlanSlot) -> some View {
        let items = slot.items.sorted { $0.sortOrder < $1.sortOrder }
        let logged = loggedMealsBySlotId[slot.id]
        let loggedElsewhere = logged == nil && store.isPlanEntryLogged(slot.id)
        let done = logged != nil || loggedElsewhere
        let tint = slotTint(slot.type)

        return Button {
            onSelectSlot(slot, logged)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: tint.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint.fg)
                    .frame(width: 38, height: 38)
                    .background(tint.bg)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(verbatim: slot.title)
                            .font(TTFont.workSans(15, weight: .semibold))
                            .foregroundStyle(TTColor.ink)
                            .lineLimit(1)
                        if let time = slot.scheduledTime, !time.isEmpty {
                            Text(verbatim: time)
                                .font(TTFont.workSans(12, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(TTColor.inkMuted)
                        }
                    }

                    if let logged {
                        let status = MealPlanMatchStatus.evaluate(
                            loggedKcal: logged.macros.calories, loggedProtein: logged.macros.protein,
                            plannedKcal: slot.plannedKcal, plannedProtein: slot.plannedProtein
                        )
                        HStack(spacing: 6) {
                            HStack(spacing: 4) {
                                Image(systemName: status.symbol).font(.system(size: 10, weight: .bold))
                                Text(verbatim: status.title).font(TTFont.workSans(11, weight: .semibold))
                            }
                            .foregroundStyle(status.foreground)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(status.background).clipShape(Capsule())
                            Text(verbatim: "\(logged.macros.calories) kcal")
                                .font(TTFont.workSans(13, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(TTColor.inkMuted)
                        }
                    } else if loggedElsewhere {
                        Text("Logged")
                            .font(TTFont.workSans(13, weight: .medium))
                            .foregroundStyle(green)
                    } else {
                        let itemsLabel = String(localized: "\(items.count) items")
                        Text(verbatim: "\(slot.plannedKcal) kcal · P \(Int(slot.plannedProtein.rounded()))g · \(itemsLabel)")
                            .font(TTFont.workSans(13, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(TTColor.inkMuted)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if done {
                    HStack(spacing: 6) {
                        if let url = logged?.photoUrl, !url.isEmpty {
                            TTMealPhoto(urlString: url)
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(green)
                        if !loggedElsewhere {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(NutStyle.mute)
                        }
                    }
                    .accessibilityHidden(true)
                } else {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(TTColor.actionOrange)
                        .frame(width: 36, height: 36)
                        .background(TTColor.actionOrange.opacity(0.14))
                        .clipShape(Circle())
                        .accessibilityHidden(true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TTColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(TTColor.ink.opacity(0.06), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.035), radius: 6, y: 2)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(loggedElsewhere)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(done ? "Logged" : "Not logged"))
        .accessibilityHint(Text(logged == nil ? "Opens this meal to log it" : "Opens this meal to edit it"))
    }

    // MARK: Actions

    private func logSupplement(_ item: MealPlanItem, slotId: String) {
        guard busyId == nil else { return }
        busyId = item.id; errorText = nil
        let store = self.store
        Task {
            do {
                try await store.logPlanSupplement(item, slotId: slotId)
                busyId = nil
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                NotificationCenter.default.post(name: .ttMealSaved, object: nil)
            } catch {
                busyId = nil
                errorText = error.localizedDescription.isEmpty ? String(localized: "Couldn’t save entry") : error.localizedDescription
            }
        }
    }
}
