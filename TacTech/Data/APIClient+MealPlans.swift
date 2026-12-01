import Foundation

// Coach-designed meal plans (`app/api/routers/meal_plans.py`). Always called through `APIClient.shared`.
extension APIClient {

    /// `GET /foods/search?q=&category=&limit=` — foods and the seeded supplements. `category`: "all" | "food" | "supplement".
    func searchFoods(query: String, category: String = "all", limit: Int = 30) async throws -> [FoodSearchResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
        let response: FoodSearchResponse = try await send(path: "/foods/search?q=\(encoded)&category=\(category)&limit=\(limit)", method: .get)
        return response.items ?? []
    }

    // MARK: Trainer

    func fetchTrainerMealPlans(includeArchived: Bool = true) async throws -> [MealPlanSummary] {
        try await sendArray("/trainer/meal-plans?include_archived=\(includeArchived ? "true" : "false")")
    }

    func fetchTrainerMealPlan(id: String) async throws -> MealPlanDetail {
        try await send(path: "/trainer/meal-plans/\(id)", method: .get)
    }

    func createMealPlan(_ body: CreateMealPlanBody) async throws -> MealPlanDetail {
        try await send(path: "/trainer/meal-plans", method: .post, body: body)
    }

    func updateMealPlan(id: String, _ body: UpdateMealPlanBody) async throws -> MealPlanDetail {
        try await send(path: "/trainer/meal-plans/\(id)", method: .patch, body: body)
    }

    func deleteMealPlan(id: String) async throws {
        try await sendVoid(path: "/trainer/meal-plans/\(id)", method: .delete, body: EmptyBody())
    }

    func assignMealPlan(planId: String, _ body: AssignMealPlanBody) async throws -> MealPlanAssignment {
        try await send(path: "/trainer/meal-plans/\(planId)/assign", method: .post, body: body)
    }

    /// `POST /trainer/meal-plans/{id}/deactivate` — ends the trainee's active assignment of this plan.
    func unassignMealPlan(planId: String, traineeId: String) async throws {
        try await sendVoid(path: "/trainer/meal-plans/\(planId)/deactivate", method: .post, body: DeactivateMealPlanBody(traineeId: traineeId))
    }

    /// `GET /trainer/trainees/{id}/meal-plan-adherence?date=YYYY-MM-DD` (Phase 4).
    func fetchMealPlanAdherence(traineeId: String, date: Date = Date()) async throws -> MealPlanAdherenceResponse {
        let day = DateFormatter()
        day.calendar = Calendar(identifier: .gregorian)
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        return try await send(path: "/trainer/trainees/\(traineeId)/meal-plan-adherence?date=\(day.string(from: date))", method: .get)
    }

    // MARK: Trainee

    /// `GET /trainee/meal-plan/active?date=YYYY-MM-DD` (with `completedSlotIds`); `nil` when no plan is assigned (404).
    func fetchTraineeMealPlan(date: Date = Date()) async throws -> TraineeMealPlanResponse? {
        let day = DateFormatter()
        day.calendar = Calendar(identifier: .gregorian)
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        do {
            let plan: TraineeMealPlanResponse = try await send(path: "/trainee/meal-plan/active?date=\(day.string(from: date))", method: .get)
            return plan
        } catch let error as AppError where error.isNotFound {
            return nil
        }
    }
}
