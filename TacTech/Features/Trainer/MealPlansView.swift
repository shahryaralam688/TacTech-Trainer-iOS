import SwiftUI

// MARK: - Plans hub: Workouts | Nutrition

enum TrainerPlansSection: String, CaseIterable, Identifiable {
    case workouts, nutrition
    var id: String { rawValue }
    var title: LocalizedStringKey { self == .workouts ? "Workouts" : "Nutrition" }
}

/// The sleek "Workouts | Nutrition" switch shown at the top of both plan lists.
struct TrainerPlansSectionPill: View {
    @Binding var selection: TrainerPlansSection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(TrainerPlansSection.allCases) { section in
                Button {
                    guard selection != section else { return }
                    if reduceMotion { selection = section } else { withAnimation(.easeInOut(duration: 0.2)) { selection = section } }
                } label: {
                    Text(section.title)
                        .font(TTFont.workSans(15, weight: selection == section ? .semibold : .medium))
                        .foregroundStyle(selection == section ? Color.black : Color(white: 0.4))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selection == section ? Color.white : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == section ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color(white: 0.92))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Mounted by `TrainerRootView` for the Plans tab. Both lists keep their own dark collapsing header.
struct TrainerPlansHubView: View {
    @State private var section: TrainerPlansSection = .workouts
    @State private var nutritionMounted = false

    var body: some View {
        ZStack {
            WorkoutPlansView(sectionSwitch: $section)
                .opacity(section == .workouts ? 1 : 0)
                .allowsHitTesting(section == .workouts)
                .accessibilityHidden(section != .workouts)
                .transformPreference(TTRootTabBarVisibleKey.self) { visible in
                    if section != .workouts { visible = true }
                }
            if nutritionMounted {
                MealPlansView(sectionSwitch: $section)
                    .opacity(section == .nutrition ? 1 : 0)
                    .allowsHitTesting(section == .nutrition)
                    .accessibilityHidden(section != .nutrition)
                    .transformPreference(TTRootTabBarVisibleKey.self) { visible in
                        if section != .nutrition { visible = true }
                    }
            }
        }
        .onChange(of: section) { _, new in
            if new == .nutrition { nutritionMounted = true }
        }
    }
}

// MARK: - Meal plans list

private enum MealPlanSort: String, CaseIterable, Identifiable {
    case newest, highestKcal, title
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .newest: "Newest"
        case .highestKcal: "Highest kcal"
        case .title: "Title"
        }
    }
    var short: String {
        switch self {
        case .newest: String(localized: "Newest")
        case .highestKcal: String(localized: "Highest kcal")
        case .title: String(localized: "Title")
        }
    }
}

struct MealPlansView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.ttRootTabBarClearance) private var tabBarClearance
    var sectionSwitch: Binding<TrainerPlansSection>? = nil

    @State private var query = ""
    @Namespace private var searchNS
    @State private var showSearch = false
    /// False once the search pill has scrolled away: the pinned row then shows a small search button.
    @State private var searchVisible = true
    @State private var goalFilter: MealGoalTag?
    /// Show the archived plans instead of the active ones.
    @State private var showArchived = false
    @AppStorage("trainer.mealPlans.sort") private var sortRaw = MealPlanSort.newest.rawValue
    @State private var showCreate = false
    @State private var selected: MealPlanSummary?
    @State private var didLoad = false
    @State private var toast: TTToastMessage?

    private let canvas = TTColor.pageCanvas

    private var sort: MealPlanSort { MealPlanSort(rawValue: sortRaw) ?? .newest }
    private var plans: [MealPlanSummary] { store.trainerMealPlans.filter { !$0.isArchived } }
    private var archivedPlans: [MealPlanSummary] { store.trainerMealPlans.filter(\.isArchived) }

    private var filtered: [MealPlanSummary] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let list = (showArchived ? archivedPlans : plans).filter { plan in
            (goalFilter == nil || plan.goal == goalFilter)
                && (q.isEmpty || plan.title.lowercased().contains(q) || plan.goal.title.lowercased().contains(q))
        }
        switch sort {
        case .newest: return list.sorted { $0.updatedAt > $1.updatedAt }
        case .highestKcal: return list.sorted { ($0.targetKcal ?? 0) > ($1.targetKcal ?? 0) }
        case .title: return list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }

    var body: some View {
        NavigationStack {
            TTCollapsingHeaderScreen(
                sheetFill: canvas,
                headerBackground: TTColor.charcoal,
                topRadius: { _ in TTSheetChrome.pageTopRadius },
                pinsBelowCollapsedHeader: true,
                topAnchorID: "mealPlansTop",
                onRefresh: { await reload() },
                header: { progress in
                    trainerListHeader(
                        title: "Meal Plans",
                        subtitle: String(localized: "\(plans.count) in total"),
                        trailingIcon: .plus,
                        collapseProgress: progress,
                        accessibilityLabel: String(localized: "New plan"),
                        trailingTitle: "New plan"
                    ) { showCreate = true }
                }
            ) {
                LazyVStack(alignment: .leading, spacing: 12, pinnedViews: [.sectionHeaders]) {
                    if let sectionSwitch {
                        TrainerPlansSectionPill(selection: sectionSwitch)
                            .padding(.horizontal, 16)
                            .padding(.top, 16)
                    }
                    TTSearchEntryPill(
                        placeholder: TTSearchCopy.mealPlans.pillPlaceholder,
                        query: query,
                        namespace: searchNS
                    ) {
                        showSearch = true
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, sectionSwitch == nil ? 16 : 0)
                    .onAppear { searchVisible = true }
                    .onDisappear { searchVisible = false }

                    Section {
                        VStack(alignment: .leading, spacing: 12) {
                            if !didLoad && store.trainerMealPlans.isEmpty {
                                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                            } else if filtered.isEmpty {
                                emptyState
                            } else {
                                ForEach(filtered) { plan in card(plan) }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, tabBarClearance + 32)
                    } header: {
                        controlsRow
                    }
                }
            }
            .background(TTColor.charcoal.ignoresSafeArea(edges: .top))
            .ttHideSystemNavigationBar()
            .ttSyncRootTabBarWithNavigationDepth()
            .ttToast($toast)
            .task { await reload() }
            .sheet(isPresented: $showCreate) {
                CreateMealPlanView(editing: nil) { _ in
                    toast = TTToastMessage(text: String(localized: "Meal plan created"), style: .success)
                    Task { await reload() }
                }
                .ttModalSheetPresentation()
            }
            .navigationDestination(item: $selected) { plan in
                MealPlanDetailView(planId: plan.id, titleHint: plan.title) { message in
                    if let message { toast = TTToastMessage(text: message, style: .success) }
                    Task { await reload() }
                }
            }
            .ttSearchOverlay(
                isPresented: $showSearch,
                catalog: .mealPlans(plans: showArchived ? archivedPlans : plans, trainerId: store.currentTrainer?.id ?? "local"),
                namespace: searchNS,
                refined: true,
                onOutcome: handleSearchOutcome
            )
        }
    }

    private func handleSearchOutcome(_ outcome: TTSearchOutcome) {
        let pool = showArchived ? archivedPlans : plans
        switch outcome {
        case .item(let id):
            query = ""
            goalFilter = nil
            selected = pool.first { $0.id == id }
        case .category(let id):
            query = ""
            goalFilter = MealGoalTag(rawValue: id)
        case .offer:
            if pool.isEmpty { showCreate = true } else { selected = pool.first }
        case .applyQuery(let q):
            goalFilter = nil
            query = q
        case .dismissed:
            break
        }
    }

    private func reload() async {
        await store.loadTrainerMealPlans()
        didLoad = true
    }

    // MARK: Controls (same pill pattern as the workout plans: menus, no horizontal scrolling)

    private var controlsRow: some View {
        HStack(spacing: 8) {
            if !searchVisible {
                // Opens search right here once the pill has scrolled away.
                TTSearchRowButton(accessibilityLabel: "Search meal plans") { showSearch = true }
            }

            Menu {
                Picker("Sort by", selection: $sortRaw) {
                    ForEach(MealPlanSort.allCases) { option in
                        Text(option.title).tag(option.rawValue)
                    }
                }
            } label: {
                controlPill(icon: "arrow.up.arrow.down", text: sort.short, active: sort != .newest)
            }
            .accessibilityLabel(Text(String(format: String(localized: "Sort: %@"), sort.short)))
            .ttSearchRowFade()

            Menu {
                Picker("Goal", selection: $goalFilter) {
                    Text("All goals").tag(MealGoalTag?.none)
                    ForEach(MealGoalTag.allCases) { goal in
                        Text(goal.title).tag(MealGoalTag?.some(goal))
                    }
                }
            } label: {
                controlPill(
                    icon: "line.3.horizontal.decrease",
                    text: goalFilter?.title ?? String(localized: "All goals"),
                    active: goalFilter != nil
                )
            }
            .accessibilityLabel(Text(String(format: String(localized: "Goal: %@"), goalFilter?.title ?? String(localized: "All goals"))))
            .ttSearchRowFade()

            if !archivedPlans.isEmpty || showArchived {
                Button { showArchived.toggle() } label: {
                    controlPill(
                        icon: "archivebox",
                        text: archivedPlans.isEmpty ? String(localized: "Archived") : "\(String(localized: "Archived")) · \(archivedPlans.count)",
                        active: showArchived
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(showArchived ? .isSelected : [])
                .ttSearchRowFade()
            }
            Spacer(minLength: 0)
        }
        .ttSearchRowAnchor()
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(canvas)
    }

    private func controlPill(icon: String, text: String, active: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
            Text(text).font(TTFont.workSans(14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(active ? .white : TTColor.ink)
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(active ? Color.black : TTColor.subtleCard)
        .clipShape(Capsule())
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "fork.knife.circle.fill").font(.system(size: 34)).foregroundStyle(TTColor.actionOrange)
                .accessibilityHidden(true)
            Text(showArchived ? "No archived plans" : (plans.isEmpty ? "No meal plans yet" : "No plans match"))
                .font(TTFont.workSans(17, weight: .bold)).foregroundStyle(TTColor.ink)
            Text(showArchived ? "Archived plans appear here. You can restore them anytime." : (plans.isEmpty ? "Build a daily plan with meals, supplements and water, then assign it to a trainee." : "Try another goal or search."))
                .font(TTFont.body(14)).foregroundStyle(TTColor.inkMuted).multilineTextAlignment(.center)
            if plans.isEmpty && !showArchived {
                Button { showCreate = true } label: {
                    Text("New plan")
                        .font(TTFont.workSans(15, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 22).frame(minHeight: 48)
                        .background(TTColor.actionOrange)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(TTColor.subtleCard)
        .clipShape(RoundedRectangle(cornerRadius: TTCardTokens.corner, style: .continuous))
    }

    // MARK: Card (same structure as the workout plan card)

    private func card(_ plan: MealPlanSummary) -> some View {
        let count = plan.assignedCount ?? 0
        var summary = [plan.goal.title]
        if (plan.targetKcal ?? 0) > 0 { summary.append("\((plan.targetKcal ?? 0).formatted()) kcal") }
        summary.append(String(localized: "\(plan.slotCount ?? 0) slots"))
        return Button { selected = plan } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(TTColor.actionOrange.opacity(0.12))
                        Image(systemName: "fork.knife").font(.system(size: 19, weight: .semibold)).foregroundStyle(TTColor.actionOrange)
                    }
                    .frame(width: 44, height: 44)

                    Text(verbatim: plan.title)
                        .font(TTFont.workSans(17, weight: .semibold)).foregroundStyle(TTColor.ink)
                        .multilineTextAlignment(.leading).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    TTIcon(icon: .chevronRight, size: 16).foregroundStyle(TTColor.inkSubtle)
                }

                Text(verbatim: summary.joined(separator: " · "))
                    .font(TTFont.textSM(.medium)).foregroundStyle(TTColor.inkMuted).lineLimit(1)

                if (plan.targetKcal ?? 0) > 0 {
                    Text(verbatim: "P \(Int((plan.targetProteinG ?? 0).rounded()))g · C \(Int((plan.targetCarbsG ?? 0).rounded()))g · F \(Int((plan.targetFatG ?? 0).rounded()))g")
                        .font(TTFont.workSans(13, weight: .medium)).monospacedDigit().foregroundStyle(TTColor.ink)
                }

                if count > 0 || plan.isArchived {
                    HStack(spacing: 6) {
                        if count > 0 {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 14, weight: .semibold)).foregroundStyle(TTColor.success).accessibilityHidden(true)
                            Text("Assigned to \(count)")
                                .font(TTFont.workSans(13, weight: .semibold)).foregroundStyle(TTColor.ink)
                        }
                        Spacer(minLength: 0)
                        if plan.isArchived {
                            Text("Archived")
                                .font(TTFont.workSans(11, weight: .semibold)).foregroundStyle(TTColor.inkMuted)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color(white: 0.9)).clipShape(Capsule())
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TTColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(TTColor.ink.opacity(0.06), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.04), radius: 8, y: 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

struct MealGoalBadge: View {
    let goal: MealGoalTag
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: goal.symbol).font(.system(size: 11, weight: .bold))
            Text(goal.title).font(TTFont.workSans(12, weight: .semibold))
        }
        .foregroundStyle(Color(red: 194 / 255, green: 65 / 255, blue: 12 / 255))
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(TTColor.actionOrange.opacity(0.12))
        .clipShape(Capsule())
    }
}

// MARK: - Plan detail (pushed, like the workout plan detail)

struct MealPlanDetailView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let planId: String
    let titleHint: String
    /// Called after a change (toast text, or nil) so the list can reload.
    let onChanged: (String?) -> Void

    @State private var plan: MealPlanDetail?
    @State private var loadFailed = false
    @State private var showEdit = false
    @State private var showDeleteConfirm = false
    @State private var working = false
    @State private var selectedTraineeId = ""
    @State private var syncTargets = false
    @State private var isAssigning = false
    @State private var assignSucceeded = false
    @State private var celebrateAssign = false
    @State private var feedbackToast: TTToastMessage?
    @State private var actionError: String?

    private let canvas = TTColor.pageCanvas
    private let cardFill = Color(red: 243 / 255, green: 243 / 255, blue: 244 / 255)

    var body: some View {
        TTCollapsingHeaderScreen(
            sheetFill: canvas,
            headerBackground: TTColor.charcoal,
            topRadius: { _ in TTSheetChrome.pageTopRadius },
            header: { progress in
                TTDarkPageHeader(title: plan?.title ?? titleHint, collapseProgress: progress) { dismiss() }
            }
        ) {
            VStack(alignment: .leading, spacing: 12) {
                if let plan {
                    overviewCard(plan)
                    managePlanCard(plan)

                    let slots = plan.slots.sorted { $0.sortOrder < $1.sortOrder }
                    let mealSlots = slots.filter { $0.type != .supplements }
                    let supplementSlots = slots.filter { $0.type == .supplements }
                    if !mealSlots.isEmpty {
                        sectionLabel("Meal slots")
                        ForEach(mealSlots) { slot in slotCard(slot) }
                    }
                    if !supplementSlots.isEmpty {
                        sectionLabel("Supplements")
                        ForEach(supplementSlots) { slot in slotCard(slot) }
                    }

                    if let trainer = store.currentTrainer {
                        sectionLabel("Assign")
                        assignCard(plan, trainer: trainer)
                    }
                } else if loadFailed {
                    TTLoadError(title: "Couldn’t load this plan") { Task { await load() } }.padding(.top, 24)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                }

                if let actionError {
                    Text(actionError).font(TTFont.caption(13)).foregroundStyle(TTColor.danger)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
        .background(TTColor.charcoal.ignoresSafeArea(edges: .top))
        .ttHideSystemNavigationBar()
        .task { await load() }
        .onAppear {
            if let trainer = store.currentTrainer, selectedTraineeId.isEmpty {
                selectedTraineeId = store.trainees(for: trainer).first?.id ?? ""
            }
        }
        .sheet(isPresented: $showEdit) {
            if let plan {
                CreateMealPlanView(editing: plan) { _ in
                    onChanged(String(localized: "Meal plan updated"))
                    Task { await load() }
                }
                .ttModalSheetPresentation()
            }
        }
        .confirmationDialog("Delete this meal plan?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Trainees it is assigned to will no longer see it.")
        }
        .ttAssignSuccessChrome(toast: $feedbackToast, celebrate: $celebrateAssign)
    }

    private func load() async {
        loadFailed = false
        do { plan = try await store.mealPlanDetail(id: planId) } catch { if plan == nil { loadFailed = true } }
    }

    // MARK: Cards

    private func overviewCard(_ plan: MealPlanDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                MealGoalBadge(goal: plan.goal)
                if plan.isArchived {
                    Text("Archived")
                        .font(TTFont.workSans(11, weight: .semibold)).foregroundStyle(TTColor.inkMuted)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color(white: 0.9)).clipShape(Capsule())
                }
                Spacer(minLength: 0)
            }
            Text(verbatim: plan.totals.summaryLine)
                .font(TTFont.workSans(15, weight: .semibold)).monospacedDigit().foregroundStyle(TTColor.ink)
            HStack(spacing: 6) {
                Image(systemName: "drop.fill").foregroundStyle(Color.blue.opacity(0.7)).accessibilityHidden(true)
                Text(verbatim: String(format: "%.1f L", plan.waterLiters))
                    .font(TTFont.body(14)).foregroundStyle(TTColor.inkMuted)
            }
            if let notes = plan.coachNotes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                Text(verbatim: notes).font(TTFont.body(14)).foregroundStyle(TTColor.inkMuted)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardFill)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func managePlanCard(_ plan: MealPlanDetail) -> some View {
        HStack(spacing: 10) {
            manageButton("Edit", tint: TTColor.ink, fill: Color.white) { TTIcon(icon: .pencil1, filled: true, size: 14) } action: { showEdit = true }
            if plan.isArchived {
                manageButton("Restore", tint: TTColor.ink, fill: Color.white) { Image(systemName: "arrow.uturn.backward").font(.system(size: 14, weight: .semibold)) } action: { restore(plan) }
            } else {
                manageButton("Archive", tint: TTColor.ink, fill: Color.white) { Image(systemName: "archivebox").font(.system(size: 14, weight: .semibold)) } action: { archive(plan) }
            }
            manageButton("Delete", tint: TTColor.danger, fill: TTColor.danger.opacity(0.1)) { TTIcon(icon: .trash1, filled: true, size: 14) } action: { showDeleteConfirm = true }
        }
    }

    private func manageButton<Icon: View>(
        _ title: LocalizedStringKey, tint: Color, fill: Color,
        @ViewBuilder icon: () -> Icon, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                icon()
                Text(title).font(TTFont.workSans(15, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity).frame(height: 48)
            .background(fill)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(working)
    }

    private func slotCard(_ slot: MealPlanSlot) -> some View {
        let items = slot.items.sorted { $0.sortOrder < $1.sortOrder }
        let kcal = items.reduce(0) { $0 + $1.kcal }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: slot.type.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(TTColor.actionOrange)
                    .accessibilityHidden(true)
                Text(verbatim: slot.title).font(TTFont.workSans(15, weight: .bold)).foregroundStyle(TTColor.ink)
                Spacer(minLength: 8)
                if let time = slot.scheduledTime, !time.isEmpty {
                    Text(verbatim: time).font(TTFont.workSans(13, weight: .medium)).monospacedDigit().foregroundStyle(TTColor.inkMuted)
                }
                if kcal > 0 {
                    Text(verbatim: "\(kcal) kcal").font(TTFont.workSans(13, weight: .semibold)).monospacedDigit().foregroundStyle(TTColor.ink)
                }
            }
            if items.isEmpty {
                Text("No items").font(TTFont.body(13)).foregroundStyle(TTColor.inkMuted)
            }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: item.name).font(TTFont.workSans(14, weight: .semibold)).foregroundStyle(TTColor.ink)
                        Spacer(minLength: 8)
                        Text(verbatim: "\(item.kcal) kcal").font(TTFont.workSans(13, weight: .semibold)).monospacedDigit().foregroundStyle(TTColor.ink)
                    }
                    Text(verbatim: "\(item.quantity.formatted(.number.precision(.fractionLength(0...1)))) \(item.unit) · P \(Int(item.proteinG.rounded()))g · C \(Int(item.carbsG.rounded()))g · F \(Int(item.fatG.rounded()))g")
                        .font(TTFont.workSans(12, weight: .regular)).monospacedDigit().foregroundStyle(TTColor.inkMuted)
                    if let n = item.timingNote, !n.isEmpty { Text(verbatim: n).font(TTFont.caption(12)).foregroundStyle(TTColor.inkMuted) }
                    if let n = item.swapNote, !n.isEmpty { Text(verbatim: "↔ \(n)").font(TTFont.caption(12)).foregroundStyle(TTColor.inkMuted) }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TTColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(TTColor.ink.opacity(0.06), lineWidth: 1))
    }

    /// Same card as the workout plan's: trainee picker, then the primary action with the success morph.
    private func assignCard(_ plan: MealPlanDetail, trainer: TrainerProfile) -> some View {
        let trainees = store.trainees(for: trainer)
        return VStack(alignment: .leading, spacing: 12) {
            if trainees.isEmpty {
                Text("No trainees on your roster yet.").font(TTFont.body(14)).foregroundStyle(TTColor.inkMuted)
            } else {
                Picker("Trainee", selection: $selectedTraineeId) {
                    Text("Select trainee").tag("")
                    ForEach(trainees) { trainee in
                        Text(store.user(forTrainee: trainee)?.name ?? String(localized: "Trainee")).tag(trainee.id)
                    }
                }
                .pickerStyle(.menu)
                .onAppear {
                    if selectedTraineeId.isEmpty || !trainees.contains(where: { $0.id == selectedTraineeId }) {
                        selectedTraineeId = trainees.first?.id ?? ""
                    }
                }

                Toggle(isOn: $syncTargets) {
                    Text("Also update trainee's daily calorie goal")
                        .font(TTFont.workSans(15, weight: .medium)).foregroundStyle(TTColor.ink)
                }
                .tint(TTColor.actionOrange)
                .frame(minHeight: 44)
            }

            TTAssignSuccessButton(
                title: "Assign plan",
                isEnabled: !selectedTraineeId.isEmpty && !plan.isArchived,
                isLoading: isAssigning,
                showSuccess: assignSucceeded
            ) {
                Task { await assignSelected(plan) }
            }
        }
        .padding(14)
        .background(cardFill)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func sectionLabel(_ title: LocalizedStringKey) -> some View {
        Text(title).font(TTFont.workSans(15, weight: .bold)).foregroundStyle(TTColor.ink).padding(.top, 4)
    }

    // MARK: Actions

    private func assignSelected(_ plan: MealPlanDetail) async {
        actionError = nil
        guard !selectedTraineeId.isEmpty else { return }
        isAssigning = true
        defer { isAssigning = false }
        do {
            try await store.assignMealPlan(planId: plan.id, traineeId: selectedTraineeId, startDate: Date(), notes: nil, syncMacroTargets: syncTargets)
            let name = store.trainees.first(where: { $0.id == selectedTraineeId }).flatMap { store.user(forTrainee: $0)?.name } ?? String(localized: "Trainee")
            TTAssignSuccessFeedback.play(toast: $feedbackToast, celebrate: $celebrateAssign, planTitle: plan.title, traineeName: name)
            withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) { assignSucceeded = true }
            onChanged(nil)
            try? await Task.sleep(for: .milliseconds(1400))
            withAnimation(.easeOut(duration: 0.2)) { assignSucceeded = false }
        } catch {
            actionError = error.localizedDescription
            feedbackToast = TTToastMessage(text: "Couldn’t assign plan", style: .error, subtitle: error.localizedDescription)
        }
    }

    private func archive(_ plan: MealPlanDetail) {
        working = true; actionError = nil
        Task {
            do {
                try await store.updateMealPlan(id: plan.id, UpdateMealPlanBody(isArchived: true))
                working = false
                onChanged(String(localized: "Meal plan archived"))
                dismiss()
            } catch { working = false; actionError = error.localizedDescription }
        }
    }

    private func restore(_ plan: MealPlanDetail) {
        working = true; actionError = nil
        Task {
            do {
                try await store.updateMealPlan(id: plan.id, UpdateMealPlanBody(isArchived: false))
                working = false
                onChanged(String(localized: "Meal plan restored"))
                dismiss()
            } catch { working = false; actionError = error.localizedDescription }
        }
    }

    private func delete() {
        working = true; actionError = nil
        Task {
            do {
                try await store.deleteMealPlan(id: planId)
                working = false
                onChanged(String(localized: "Meal plan deleted"))
                dismiss()
            } catch { working = false; actionError = error.localizedDescription }
        }
    }
}
