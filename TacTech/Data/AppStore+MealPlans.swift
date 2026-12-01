import Foundation

// Coach-designed meal plans: trainer list / create / edit / delete / assign, the trainee's active plan, food search.
extension AppStore {

    func loadTrainerMealPlans() async {
        guard session?.role == .trainer else { return }
        // Active and archived plans together; the screen splits them.
        if let list = try? await api.fetchTrainerMealPlans(includeArchived: true) { trainerMealPlans = list }
    }

    func mealPlanDetail(id: String) async throws -> MealPlanDetail {
        try await api.fetchTrainerMealPlan(id: id)
    }

    @discardableResult
    func createMealPlan(_ body: CreateMealPlanBody) async throws -> MealPlanDetail {
        let created = try await api.createMealPlan(body)
        await loadTrainerMealPlans()
        return created
    }

    @discardableResult
    func updateMealPlan(id: String, _ body: UpdateMealPlanBody) async throws -> MealPlanDetail {
        let updated = try await api.updateMealPlan(id: id, body)
        await loadTrainerMealPlans()
        return updated
    }

    func deleteMealPlan(id: String) async throws {
        try await api.deleteMealPlan(id: id)
        trainerMealPlans.removeAll { $0.id == id }
    }

    @discardableResult
    func assignMealPlan(planId: String, traineeId: String, startDate: Date, notes: String?, syncMacroTargets: Bool = false) async throws -> MealPlanAssignment {
        let day = DateFormatter()
        day.calendar = Calendar(identifier: .gregorian)
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let trimmed = notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        let assignment = try await api.assignMealPlan(
            planId: planId,
            AssignMealPlanBody(
                traineeId: traineeId, startDate: day.string(from: startDate),
                customNotes: (trimmed ?? "").isEmpty ? nil : trimmed, syncMacroTargets: syncMacroTargets
            )
        )
        await loadTrainerMealPlans()
        return assignment
    }

    func mealPlanAdherence(traineeId: String, date: Date) async throws -> MealPlanAdherenceResponse {
        try await api.fetchMealPlanAdherence(traineeId: traineeId, date: date)
    }

    func unassignMealPlan(planId: String, traineeId: String) async throws {
        try await api.unassignMealPlan(planId: planId, traineeId: traineeId)
    }

    /// Trainee: the plan the coach assigned (nil = none). Keeps the last plan when the request fails.
    func loadActiveTraineeMealPlan(for date: Date = Date()) async {
        guard session?.role == .trainee else { return }
        do { activeTraineeMealPlan = try await api.fetchTraineeMealPlan(date: date) } catch { return }
    }

    /// `GET /foods/search`. Falls back to the foods that ship with the app when the request fails (offline).
    func searchFoods(query: String, category: String = "all", limit: Int = 30) async -> [FoodSearchResult] {
        if let found = try? await api.searchFoods(query: query, category: category, limit: limit) { return found }
        guard category != "supplement" else { return [] }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let local = q.isEmpty
            ? foodCatalog.prefix(limit).map(FoodSearchResult.init(local:))
            : foodCatalog
                .filter { $0.name.lowercased().contains(q) || $0.keywords.contains { $0.lowercased().contains(q) } }
                .map(FoodSearchResult.init(local:))
        return Array(local.prefix(limit))
    }

    // MARK: Trainee: logging the coach's plan

    private var planLogsKey: String? {
        guard let uid = session?.userId else { return nil }
        let day = DateFormatter()
        day.calendar = Calendar(identifier: .gregorian)
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        return "tactech.planLogs.\(uid).\(day.string(from: Date()))"
    }

    /// Reads today's "what I logged from the plan" map (kept on this device; it resets each day).
    func loadPlanLogs() {
        guard let key = planLogsKey else { planLoggedMeals = [:]; return }
        planLoggedMeals = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
    }

    private func recordPlanLog(_ id: String, mealId: String) {
        planLoggedMeals[id] = mealId
        if let key = planLogsKey { UserDefaults.standard.set(planLoggedMeals, forKey: key) }
    }

    /// True while the meal saved for this slot / supplement still exists (deleting it un-checks the plan row).
    func isPlanEntryLogged(_ id: String) -> Bool {
        guard let traineeId = currentTrainee?.id else { return false }
        let today = meals(for: traineeId, on: Date()).filter { !$0.isPlanned }
        if let mealId = planLoggedMeals[id], today.contains(where: { $0.id == mealId }) { return true }
        if today.contains(where: { $0.mealPlanSlotId == id }) { return true }
        // The server's list for today (also covers another device).
        return activeTraineeMealPlan?.completedSlotIds?.contains(id) == true
    }

    /// A supplement pill: its own record, or - when the supplements slot is complete on the server but this device has
    /// no record of which pills (another device) - all of that slot's pills.
    func isPlanSupplementLogged(_ item: MealPlanItem, in slot: MealPlanSlot) -> Bool {
        if isLocallyLogged(item.id) { return true }
        let anyLocal = slot.items.contains { isLocallyLogged($0.id) }
        return !anyLocal && isPlanEntryLogged(slot.id)
    }

    private func isLocallyLogged(_ id: String) -> Bool {
        guard let traineeId = currentTrainee?.id, let mealId = planLoggedMeals[id] else { return false }
        return meals(for: traineeId, on: Date()).contains { $0.id == mealId && !$0.isPlanned }
    }

    /// A slot meal was saved from the pre-filled tray: remember it and take the server's completed list again.
    func notePlanSlotLogged(slotId: String, mealId: String) async {
        recordPlanLog(slotId, mealId: mealId)
        await loadActiveTraineeMealPlan()
    }

    /// Logs a planned slot as eaten right now (its foods become the meal's items).
    @discardableResult
    func logPlanSlot(_ slot: MealPlanSlot) async throws -> Meal {
        let items = slot.items.sorted { $0.sortOrder < $1.sortOrder }
        let bodies = items.map(Self.mealItemBody(from:))
        let names = items.map(\.name).joined(separator: ", ")
        let meal = Meal(
            id: UUID().uuidString, traineeId: currentTrainee?.id ?? "",
            name: names.isEmpty ? slot.title : (names.count > 60 ? String(names.prefix(57)) + "…" : names),
            eatenAt: Date(),
            portionGrams: max(1, bodies.reduce(0) { $0 + $1.grams }),
            macros: MacroEstimate(
                calories: items.reduce(0) { $0 + $1.kcal },
                protein: items.reduce(0) { $0 + $1.proteinG },
                carbs: items.reduce(0) { $0 + $1.carbsG },
                fat: items.reduce(0) { $0 + $1.fatG }
            ),
            source: "log", isEstimate: false, status: "eaten", kind: "plate",
            detail: items.count == 1 ? Self.portionText(items[0]) : String(format: String(localized: "%lld items"), items.count),
            mealPlanSlotId: slot.id
        )
        let saved = try await saveMeal(meal, sendsEatenAt: true, items: bodies)
        recordPlanLog(slot.id, mealId: saved.id)
        await loadActiveTraineeMealPlan()
        return saved
    }

    /// Logs one supplement of the plan (`kind: "supplement"`). No popup.
    @discardableResult
    func logPlanSupplement(_ item: MealPlanItem, slotId: String) async throws -> Meal {
        let meal = Meal(
            id: UUID().uuidString, traineeId: currentTrainee?.id ?? "", name: item.name, eatenAt: Date(),
            portionGrams: max(1, Self.gramsText(item)),
            macros: MacroEstimate(calories: item.kcal, protein: item.proteinG, carbs: item.carbsG, fat: item.fatG),
            source: "log", isEstimate: false, status: "eaten", kind: "supplement",
            detail: Self.portionText(item),
            mealPlanSlotId: slotId
        )
        let saved = try await saveMeal(meal, sendsEatenAt: true, items: [Self.mealItemBody(from: item)], announces: false)
        recordPlanLog(item.id, mealId: saved.id)
        await loadActiveTraineeMealPlan()
        return saved
    }

    private static func gramsText(_ item: MealPlanItem) -> Double {
        ["g", "ml"].contains(item.unit) ? item.quantity : 100
    }

    private static func portionText(_ item: MealPlanItem) -> String {
        "\(item.quantity.formatted(.number.precision(.fractionLength(0...1)))) \(item.unit)"
    }

    private static func mealItemBody(from item: MealPlanItem) -> MealItemBody {
        MealItemBody(
            name: item.name, searchKey: nil, category: item.unit == "ml" ? "drink" : "plate",
            grams: max(1, gramsText(item)), portionLabel: portionText(item), modifierLabel: nil,
            calories: item.kcal, proteinG: item.proteinG, carbsG: item.carbsG, fatG: item.fatG, fiberG: nil,
            trustSource: item.foodReferenceId == nil ? "ai_estimate" : "database_match", confidence: nil
        )
    }
}
