import SwiftUI

/// Create or edit a coach meal plan: basics, daily slots and foods, with a live macro summary.
struct CreateMealPlanView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let editing: MealPlanDetail?
    /// Called with the saved plan after a successful save.
    let onSaved: (MealPlanDetail) -> Void

    private struct DraftSlot: Identifiable {
        var id = UUID()
        var type: MealSlotType
        var title: String
        var hasTime = false
        var time = Date()
        var notes = ""
        var items: [MealPlanItemDraft] = []
    }

    private struct PickerTarget: Identifiable {
        let id = UUID()
        let slotId: UUID
        let kind: MealItemKind
        let editing: MealPlanItemDraft?
    }

    @State private var title = ""
    @State private var goal: MealGoalTag = .maintenance
    @State private var waterLiters = 3.0
    @State private var coachNotes = ""
    @State private var slots: [DraftSlot] = []
    @State private var picker: PickerTarget?
    @State private var saving = false
    @State private var errorText: String?
    @State private var loaded = false

    private var totals: MealPlanMacros {
        slots.flatMap(\.items).reduce(MealPlanMacros()) {
            MealPlanMacros(kcal: $0.kcal + $1.kcal, protein: $0.protein + $1.protein, carbs: $0.carbs + $1.carbs, fat: $0.fat + $1.fat)
        }
    }

    private var canSave: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !saving }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            summaryBar
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    basics
                    slotsSection
                    if let errorText { Text(verbatim: errorText).font(TTFont.body(13)).foregroundStyle(Color.red) }
                }
                .padding(18)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color.white.ignoresSafeArea())
        .onAppear(perform: loadIfNeeded)
        .sheet(item: $picker) { target in
            FoodItemPickerSheet(initialKind: target.kind, editing: target.editing) { item in
                apply(item, to: target)
            }
            .ttModalSheetPresentation()
        }
    }

    // MARK: Bars

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(TTColor.ink)
                    .frame(width: 36, height: 36).background(Color(white: 0.93)).clipShape(Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            Text(editing == nil ? "New meal plan" : "Edit meal plan")
                .font(TTFont.workSans(18, weight: .bold)).foregroundStyle(TTColor.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button { save() } label: {
                Group {
                    if saving { ProgressView().tint(.white) } else { Text("Save").font(TTFont.workSans(15, weight: .semibold)) }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18).frame(minHeight: 40)
                .background(TTColor.actionOrange).clipShape(Capsule())
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            .opacity(canSave ? 1 : 0.4)
        }
        .padding(.horizontal, 12).padding(.top, 8)
    }

    /// Sticky: the plan's daily totals, updated as items change.
    private var summaryBar: some View {
        HStack(spacing: 14) {
            summaryCell("\(totals.kcal.formatted())", "kcal")
            summaryCell("\(Int(totals.protein.rounded()))g", "P")
            summaryCell("\(Int(totals.carbs.rounded()))g", "C")
            summaryCell("\(Int(totals.fat.rounded()))g", "F")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(TTColor.charcoal)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 18).padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: totals.summaryLine))
    }

    private func summaryCell(_ value: String, _ label: String) -> some View {
        VStack(spacing: 0) {
            Text(verbatim: value).font(TTFont.workSans(17, weight: .bold)).monospacedDigit().foregroundStyle(.white)
            Text(verbatim: label).font(TTFont.workSans(11, weight: .medium)).foregroundStyle(.white.opacity(0.65))
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Basics

    private var basics: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Basics")
            TextField("Plan title", text: $title)
                .font(TTFont.body(16)).padding(.horizontal, 14).frame(height: 48)
                .background(TTColor.subtleCard).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MealGoalTag.allCases) { tag in
                        Button { goal = tag } label: {
                            HStack(spacing: 5) {
                                Image(systemName: tag.symbol).font(.system(size: 12, weight: .bold))
                                Text(tag.title).font(TTFont.workSans(14, weight: .semibold))
                            }
                            .foregroundStyle(goal == tag ? .white : TTColor.ink)
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .background(goal == tag ? Color.black : TTColor.subtleCard)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(goal == tag ? .isSelected : [])
                    }
                }
            }

            HStack {
                Image(systemName: "drop.fill").foregroundStyle(Color.blue.opacity(0.7)).accessibilityHidden(true)
                Text("Daily water").font(TTFont.workSans(15, weight: .medium)).foregroundStyle(TTColor.ink)
                Spacer()
                Stepper(value: $waterLiters, in: 0...10, step: 0.5) {
                    Text(verbatim: String(format: "%.1f L", waterLiters)).font(TTFont.workSans(15, weight: .semibold)).monospacedDigit()
                }
                .fixedSize()
            }
            .frame(minHeight: 44)

            TextField("Coach notes (optional)", text: $coachNotes, axis: .vertical)
                .lineLimit(2...5)
                .font(TTFont.body(15)).padding(14)
                .background(TTColor.subtleCard).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    // MARK: Slots

    private var slotsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle("Daily slots")
                Spacer()
                Menu {
                    ForEach(MealSlotType.addable) { type in
                        Button { slots.append(DraftSlot(type: type, title: type.title)) } label: {
                            Label(type.title, systemImage: type.symbol)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                        Text("Add Slot").font(TTFont.workSans(14, weight: .semibold))
                    }
                    .foregroundStyle(Color(red: 194 / 255, green: 65 / 255, blue: 12 / 255))
                    .padding(.horizontal, 12).frame(minHeight: 44)
                }
            }
            ForEach($slots) { $slot in slotCard($slot) }
        }
    }

    private func slotCard(_ slot: Binding<DraftSlot>) -> some View {
        let value = slot.wrappedValue
        let index = slots.firstIndex { $0.id == value.id } ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: value.type.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(TTColor.actionOrange)
                    .accessibilityHidden(true)
                TextField("Slot name", text: slot.title)
                    .font(TTFont.workSans(16, weight: .bold)).foregroundStyle(TTColor.ink)
                Menu {
                    Button { slot.wrappedValue.hasTime.toggle() } label: {
                        Label(value.hasTime ? "Remove time" : "Set time", systemImage: "clock")
                    }
                    Button { move(index, by: -1) } label: { Label("Move up", systemImage: "arrow.up") }.disabled(index == 0)
                    Button { move(index, by: 1) } label: { Label("Move down", systemImage: "arrow.down") }.disabled(index == slots.count - 1)
                    Button(role: .destructive) { slots.removeAll { $0.id == value.id } } label: { Label("Delete slot", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(TTColor.inkMuted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(Text(String(format: String(localized: "More options for %@"), value.title)))
            }
            if value.hasTime {
                DatePicker("Time", selection: slot.time, displayedComponents: .hourAndMinute)
                    .font(TTFont.workSans(14, weight: .medium)).frame(minHeight: 44)
            }

            ForEach(value.items) { item in
                itemRow(item, slotId: value.id)
            }

            HStack(spacing: 8) {
                addButton("Add Food", systemImage: "fork.knife") { picker = PickerTarget(slotId: value.id, kind: .food, editing: nil) }
                addButton("Add Supplement", systemImage: "pills") { picker = PickerTarget(slotId: value.id, kind: .supplement, editing: nil) }
            }
        }
        .padding(14)
        .background(TTColor.subtleCard).clipShape(RoundedRectangle(cornerRadius: TTCardTokens.corner, style: .continuous))
    }

    private func itemRow(_ item: MealPlanItemDraft, slotId: UUID) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: item.kind == .supplement ? "pills.fill" : "fork.knife")
                .font(.system(size: 12, weight: .bold)).foregroundStyle(TTColor.actionOrange)
                .frame(width: 26, height: 26).background(TTColor.actionOrange.opacity(0.12)).clipShape(Circle())
                .accessibilityHidden(true)
            Button { picker = PickerTarget(slotId: slotId, kind: item.kind, editing: item) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.name).font(TTFont.workSans(15, weight: .semibold)).foregroundStyle(TTColor.ink).multilineTextAlignment(.leading)
                    Text(verbatim: item.macroLine).font(TTFont.workSans(12, weight: .regular)).monospacedDigit().foregroundStyle(TTColor.inkMuted)
                        .multilineTextAlignment(.leading)
                    if !item.timingNote.isEmpty { Text(verbatim: item.timingNote).font(TTFont.caption(12)).foregroundStyle(TTColor.inkMuted).multilineTextAlignment(.leading) }
                    if !item.swapNote.isEmpty { Text(verbatim: "↔ \(item.swapNote)").font(TTFont.caption(12)).foregroundStyle(TTColor.inkMuted).multilineTextAlignment(.leading) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { remove(item, from: slotId) } label: {
                Image(systemName: "minus.circle.fill").font(.system(size: 20)).foregroundStyle(Color.red.opacity(0.8))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(String(format: String(localized: "Remove %@"), item.name)))
        }
    }

    private func addButton(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage).font(.system(size: 13, weight: .semibold))
                Text(title).font(TTFont.workSans(13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color(red: 194 / 255, green: 65 / 255, blue: 12 / 255))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(TTColor.actionOrange.opacity(0.12)).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title).font(TTFont.workSans(12, weight: .semibold)).tracking(1.2).foregroundStyle(TTColor.inkMuted)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Actions

    private func move(_ index: Int, by delta: Int) {
        let target = index + delta
        guard slots.indices.contains(index), slots.indices.contains(target) else { return }
        slots.swapAt(index, target)
    }

    private func remove(_ item: MealPlanItemDraft, from slotId: UUID) {
        guard let s = slots.firstIndex(where: { $0.id == slotId }) else { return }
        slots[s].items.removeAll { $0.id == item.id }
    }

    private func apply(_ item: MealPlanItemDraft, to target: PickerTarget) {
        guard let s = slots.firstIndex(where: { $0.id == target.slotId }) else { return }
        if let i = slots[s].items.firstIndex(where: { $0.id == item.id }) {
            slots[s].items[i] = item
        } else {
            slots[s].items.append(item)
        }
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let plan = editing else {
            slots = MealSlotType.starter.map { DraftSlot(type: $0, title: $0.title) }
            return
        }
        title = plan.title
        goal = plan.goal
        waterLiters = plan.waterLiters
        coachNotes = plan.coachNotes ?? ""
        slots = plan.slots.sorted { $0.sortOrder < $1.sortOrder }.map { slot in
            var draft = DraftSlot(type: slot.type, title: slot.title)
            if let t = slot.scheduledTime, let date = Self.time(from: t) { draft.hasTime = true; draft.time = date }
            draft.notes = slot.notes ?? ""
            draft.items = slot.items.sorted { $0.sortOrder < $1.sortOrder }.map { item in
                var d = MealPlanItemDraft()
                d.foodReferenceId = item.foodReferenceId
                d.kind = MealItemKind(rawValue: item.itemKind) ?? .food
                d.name = item.name; d.quantity = item.quantity; d.unit = item.unit
                d.kcal = item.kcal; d.protein = item.proteinG; d.carbs = item.carbsG; d.fat = item.fatG
                d.timingNote = item.timingNote ?? ""; d.swapNote = item.swapNote ?? ""
                return d
            }
            return draft
        }
    }

    private static func time(from text: String) -> Date? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
    }

    private static func timeText(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    private func slotBodies() -> [MealPlanSlotBody] {
        slots.enumerated().map { index, slot in
            MealPlanSlotBody(
                slotType: slot.type.rawValue,
                title: slot.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? slot.type.title : slot.title,
                scheduledTime: slot.hasTime ? Self.timeText(slot.time) : nil,
                sortOrder: index,
                notes: slot.notes.isEmpty ? nil : slot.notes,
                items: slot.items.enumerated().map { i, item in
                    MealPlanItemBody(
                        foodReferenceId: item.foodReferenceId, itemKind: item.kind.rawValue, name: item.name,
                        quantity: item.quantity, unit: item.unit, kcal: item.kcal,
                        proteinG: item.protein, carbsG: item.carbs, fatG: item.fat,
                        timingNote: item.timingNote.isEmpty ? nil : item.timingNote,
                        swapNote: item.swapNote.isEmpty ? nil : item.swapNote,
                        sortOrder: i
                    )
                }
            )
        }
    }

    private func save() {
        guard canSave else { return }
        saving = true
        errorText = nil
        let t = totals
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = coachNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                let saved: MealPlanDetail
                if let editing {
                    saved = try await store.updateMealPlan(id: editing.id, UpdateMealPlanBody(
                        title: name, goalTag: goal.rawValue,
                        targetKcal: t.kcal, targetProteinG: t.protein, targetCarbsG: t.carbs, targetFatG: t.fat,
                        waterLiters: waterLiters, coachNotes: notes, isArchived: nil, slots: slotBodies()
                    ))
                } else {
                    saved = try await store.createMealPlan(CreateMealPlanBody(
                        title: name, goalTag: goal.rawValue,
                        targetKcal: t.kcal, targetProteinG: t.protein, targetCarbsG: t.carbs, targetFatG: t.fat,
                        waterLiters: waterLiters, coachNotes: notes.isEmpty ? nil : notes, slots: slotBodies()
                    ))
                }
                saving = false
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onSaved(saved)
                dismiss()
            } catch {
                saving = false
                errorText = error.localizedDescription.isEmpty ? String(localized: "Couldn’t save the plan") : error.localizedDescription
            }
        }
    }
}
