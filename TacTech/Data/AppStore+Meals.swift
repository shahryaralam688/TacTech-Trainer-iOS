import Foundation
import Observation
import UIKit

/// A food the trainee created ("Custom food"). Stored on this device only, per user.
struct SavedCustomFood: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    /// Free text such as "1 bowl" or "250 ml".
    var portionLabel: String
    var calories: Int
    var protein: Double
    var carbs: Double
    var fat: Double
    /// "plate" | "piece" | "drink"
    var kind: String
    var grams: Double
}

extension AppStore {

    // MARK: Saved custom foods + hidden frequent meals (per user, UserDefaults)

    private var savedFoodsKey: String? { session.map { "tactech.savedFoods.\($0.userId)" } }
    private var hiddenFrequentKey: String? { session.map { "tactech.hiddenFrequent.\($0.userId)" } }

    /// Reads this user's saved foods. Called when the session is restored or signed in.
    func loadSavedFoods() {
        let defaults = UserDefaults.standard
        if let key = savedFoodsKey, let data = defaults.data(forKey: key),
           let list = try? JSONDecoder().decode([SavedCustomFood].self, from: data) {
            savedCustomFoods = list
        } else {
            savedCustomFoods = []
        }
        if let key = hiddenFrequentKey, let names = defaults.array(forKey: key) as? [String] {
            hiddenFrequentNames = Set(names)
        } else {
            hiddenFrequentNames = []
        }
    }

    private func persistSavedFoods() {
        let defaults = UserDefaults.standard
        if let key = savedFoodsKey, let data = try? JSONEncoder().encode(savedCustomFoods) { defaults.set(data, forKey: key) }
        if let key = hiddenFrequentKey { defaults.set(Array(hiddenFrequentNames), forKey: key) }
    }

    // The list is a local cache (instant, works offline). Changes apply here first, then sync in the background.

    func addSavedCustomFood(_ food: SavedCustomFood) {
        savedCustomFoods.removeAll { $0.id == food.id }
        savedCustomFoods.insert(food, at: 0)
        persistSavedFoods()
        // Undo of a delete that has not been sent yet: just cancel that delete.
        var ops = loadFoodOps()
        if ops.contains(SavedFoodOp(kind: "delete", foodId: food.id)) {
            ops.removeAll { $0 == SavedFoodOp(kind: "delete", foodId: food.id) }
            saveFoodOps(ops)
            return
        }
        enqueueFoodOp("create", food.id)
        Task { await syncSavedFoodsNow() }
    }

    func updateSavedCustomFood(_ food: SavedCustomFood) {
        if let i = savedCustomFoods.firstIndex(where: { $0.id == food.id }) {
            savedCustomFoods[i] = food
        } else {
            savedCustomFoods.insert(food, at: 0)
        }
        persistSavedFoods()
        enqueueFoodOp("update", food.id)
        Task { await syncSavedFoodsNow() }
    }

    func deleteSavedCustomFood(id: String) {
        savedCustomFoods.removeAll { $0.id == id }
        persistSavedFoods()
        var ops = loadFoodOps()
        if ops.contains(SavedFoodOp(kind: "create", foodId: id)) {
            // Never reached the server: forget it.
            ops.removeAll { $0.foodId == id }
            saveFoodOps(ops)
            return
        }
        ops.removeAll { $0.foodId == id }
        ops.append(SavedFoodOp(kind: "delete", foodId: id))
        saveFoodOps(ops)
        Task { await syncSavedFoodsNow() }
    }

    // MARK: Saved foods cloud sync (offline-first)

    private struct SavedFoodOp: Codable, Equatable {
        var kind: String   // "create" | "update" | "delete"
        var foodId: String
    }

    private var foodOpsKey: String? { session.map { "tactech.savedFoodsPending.\($0.userId)" } }
    private var foodMigratedKey: String? { session.map { "tactech.savedFoodsUploaded.\($0.userId)" } }

    private func loadFoodOps() -> [SavedFoodOp] {
        guard let key = foodOpsKey, let data = UserDefaults.standard.data(forKey: key),
              let ops = try? JSONDecoder().decode([SavedFoodOp].self, from: data) else { return [] }
        return ops
    }

    private func saveFoodOps(_ ops: [SavedFoodOp]) {
        guard let key = foodOpsKey else { return }
        if let data = try? JSONEncoder().encode(ops) { UserDefaults.standard.set(data, forKey: key) }
    }

    private func enqueueFoodOp(_ kind: String, _ id: String) {
        var ops = loadFoodOps()
        // A pending create / update already sends the latest local values.
        if kind == "update", ops.contains(where: { $0.foodId == id && ($0.kind == "create" || $0.kind == "update") }) { return }
        ops.append(SavedFoodOp(kind: kind, foodId: id))
        saveFoodOps(ops)
    }

    /// Foods saved before cloud sync existed live only on this device: upload them once.
    private func queueLocalFoodsOnce() {
        guard let key = foodMigratedKey, !UserDefaults.standard.bool(forKey: key) else { return }
        var ops = loadFoodOps()
        for food in savedCustomFoods where !ops.contains(where: { $0.foodId == food.id }) {
            ops.append(SavedFoodOp(kind: "create", foodId: food.id))
        }
        saveFoodOps(ops)
        UserDefaults.standard.set(true, forKey: key)
    }

    /// Sends the queued changes in order. Stops at the first failure (offline etc.) and keeps the rest for later.
    func syncSavedFoodsNow() async {
        guard session?.role == .trainee, !isSyncingSavedFoods else { return }
        isSyncingSavedFoods = true
        defer { isSyncingSavedFoods = false }
        while let op = loadFoodOps().first {
            var ops = loadFoodOps()
            func finish() { if let i = ops.firstIndex(of: op) { ops.remove(at: i) }; saveFoodOps(ops) }
            switch op.kind {
            case "create":
                guard let food = savedCustomFoods.first(where: { $0.id == op.foodId }) else { finish(); continue }
                do {
                    let created = try await api.createCustomFood(CustomFoodBody(food))
                    // The server's id replaces the temporary local one (also in the queue).
                    if let i = savedCustomFoods.firstIndex(where: { $0.id == op.foodId }) { savedCustomFoods[i] = created }
                    persistSavedFoods()
                    ops = loadFoodOps().map { $0.foodId == op.foodId ? SavedFoodOp(kind: $0.kind, foodId: created.id) : $0 }
                    if let i = ops.firstIndex(of: SavedFoodOp(kind: "create", foodId: created.id)) { ops.remove(at: i) }
                    saveFoodOps(ops)
                } catch { return }
            case "update":
                guard let food = savedCustomFoods.first(where: { $0.id == op.foodId }) else { finish(); continue }
                do {
                    _ = try await api.updateCustomFood(id: food.id, CustomFoodBody(food))
                    finish()
                } catch {
                    if (error as? AppError)?.isNotFound == true {
                        // Gone on the server: send it again as a new food.
                        if let i = ops.firstIndex(of: op) { ops[i].kind = "create" }
                        saveFoodOps(ops)
                    } else { return }
                }
            case "delete":
                do {
                    try await api.deleteCustomFood(id: op.foodId)
                    finish()
                } catch {
                    if (error as? AppError)?.isNotFound == true { finish() } else { return }
                }
            default:
                finish()
            }
        }
    }

    /// Quiet refresh from the server (session restore, Nutrition opens). Never wipes the local list when the request fails.
    func refreshSavedCustomFoods() async {
        guard session?.role == .trainee else { return }
        queueLocalFoodsOnce()
        await syncSavedFoodsNow()
        guard let server = try? await api.customFoods() else { return }
        let ops = loadFoodOps()
        let deleting = Set(ops.filter { $0.kind == "delete" }.map(\.foodId))
        let creating = Set(ops.filter { $0.kind == "create" }.map(\.foodId))
        let updating = Set(ops.filter { $0.kind == "update" }.map(\.foodId))
        let local = savedCustomFoods
        let pendingCreates = local.filter { creating.contains($0.id) }
        let fromServer = server
            .filter { !deleting.contains($0.id) && !creating.contains($0.id) }
            .map { s in updating.contains(s.id) ? (local.first(where: { $0.id == s.id }) ?? s) : s }
        savedCustomFoods = pendingCreates + fromServer
        persistSavedFoods()
    }

    func hideFrequentMeal(name: String) {
        hiddenFrequentNames.insert(name.lowercased())
        persistSavedFoods()
    }

    func unhideFrequentMeal(name: String) {
        hiddenFrequentNames.remove(name.lowercased())
        persistSavedFoods()
    }

    /// Frequent meals the trainee has not removed from their list.
    var visibleFrequentMeals: [FrequentMeal] {
        frequentMeals.filter { !hiddenFrequentNames.contains($0.name.lowercased()) }
    }

    // MARK: 1-tap logging of saved foods

    /// Logs a saved custom food as eaten right now. Returns the saved meal (for Undo).
    @discardableResult
    func logSavedCustomFood(_ food: SavedCustomFood) async throws -> Meal {
        let meal = Meal(
            id: UUID().uuidString, traineeId: currentTrainee?.id ?? "", name: food.name, eatenAt: Date(),
            portionGrams: max(food.grams, 1),
            macros: MacroEstimate(calories: food.calories, protein: food.protein, carbs: food.carbs, fat: food.fat),
            source: "custom", isEstimate: false, status: "eaten", kind: food.kind,
            detail: food.portionLabel.isEmpty ? nil : food.portionLabel
        )
        return try await saveMeal(meal, sendsEatenAt: true)
    }

    /// Logs a frequent meal again, as eaten right now, with its foods when it has them.
    @discardableResult
    func logFrequentMealAgain(_ m: FrequentMeal) async throws -> Meal {
        let meal = Meal(
            id: UUID().uuidString, traineeId: currentTrainee?.id ?? "", name: m.name, eatenAt: Date(),
            portionGrams: max(m.portionGrams ?? 0, 1),
            macros: MacroEstimate(calories: Int((m.calories ?? 0).rounded()), protein: m.proteinG ?? 0, carbs: m.carbsG ?? 0, fat: m.fatG ?? 0),
            source: "log", isEstimate: true, status: "eaten", kind: m.kind, detail: m.detail
        )
        let bodies = (m.mealItems ?? []).isEmpty ? nil : m.mealItems?.map(\.asBody)
        return try await saveMeal(meal, sendsEatenAt: true, items: bodies)
    }

    /// "Added <name>" with Undo (deletes that entry).
    func addedToast(for saved: Meal) -> TTToastMessage {
        TTToastMessage(
            text: String(format: String(localized: "Added %@"), saved.name),
            style: .success,
            action: TTToastAction(title: String(localized: "Undo")) { [weak self] in
                Task { @MainActor in
                    try? await self?.deleteMeal(saved)
                    await self?.refreshFrequentMeals()
                    NotificationCenter.default.post(name: .ttMealSaved, object: nil)
                }
            }
        )
    }

    /// Saves a meal. With a `photo`, it is resized (JPEG, longest side 1600 px, at most 5 MB) and uploaded first;
    /// the meal is then saved with the returned `photoUrl`. Any failure is thrown (nothing is saved on upload failure).
    @discardableResult
    func saveMeal(
        _ meal: Meal, photo: UIImage? = nil, sendsEatenAt: Bool = true, items: [MealItemBody]? = nil,
        announces: Bool = true
    ) async throws -> Meal {
        var meal = meal
        var uploadedURL: String?
        if let photo {
            let jpeg = await Task.detached(priority: .userInitiated) {
                CoachImageEncoder.jpegData(from: photo)
            }.value
            guard let jpeg else {
                throw AppError.validation(String(localized: "Couldn’t prepare this photo."))
            }
            if jpeg.count > 5 * 1024 * 1024 {
                throw AppError.validation("Photo must be 5 MB or smaller.")
            }
            let response = try await api.uploadMealPhoto(fileData: jpeg)
            uploadedURL = response.photoUrl
            meal.photoUrl = response.photoUrl
        }
        let created = try await api.createMeal(
            MealBody(
                name: meal.name,
                // Without a time the server uses its own clock (an "eaten now" entry can't be "in the future").
                eatenAt: sendsEatenAt ? meal.eatenAt : nil,
                portionGrams: meal.portionGrams,
                macros: meal.macros,
                source: meal.source,
                isEstimate: meal.isEstimate,
                mealType: meal.mealType,
                notes: meal.notes,
                photoUrl: meal.photoUrl,
                status: meal.status,
                kind: meal.kind,
                detail: meal.detail,
                items: items,
                mealPlanSlotId: meal.mealPlanSlotId
            )
        )
        if let photo, let uploadedURL, let key = TTMealPhoto.resolvedURL(uploadedURL) {
            Task { await TTRemoteImageCache.shared.store(photo, for: key) }
        }
        let saved = created ?? meal
        upsert(saved)
        Task { await refreshFrequentMeals() }
        if let trainee = currentTrainee {
            await refreshDay(for: trainee.id, on: meal.eatenAt)
        }
        if announces, session?.role == .trainee {
            let eatenToday = meals(for: saved.traineeId, on: Date()).filter { !$0.isPlanned }.reduce(0) { $0 + $1.macros.calories }
            mealFeedback = TTMealFeedbackData(
                mealName: saved.name,
                addedKcal: saved.macros.calories,
                eatenTodayKcal: eatenToday,
                goalKcal: currentTrainee?.dailyCalorieTarget ?? 0,
                isPlanned: saved.isPlanned,
                plannedTimeText: saved.isPlanned ? saved.eatenAt.formatted(date: .omitted, time: .shortened) : nil
            )
        }
        return saved
    }

    /// Sends 1–5 meal photos for AI analysis. Each image is re-drawn at most 1024 px on the long edge (this also drops
    /// EXIF/GPS) and compressed to roughly 150–250 KB, off the main actor. Throws on network/server errors.
    func analyzeMealPhotos(_ images: [UIImage], hint: String? = nil) async throws -> MealPhotosAnalysis {
        let jpegs = await Task.detached(priority: .userInitiated) {
            images.compactMap { AppStore.analysisJPEG($0) }
        }.value
        guard !jpegs.isEmpty else {
            throw AppError.validation(String(localized: "Couldn’t prepare this photo."))
        }
        return try await api.analyzeMealPhotos(jpegs: jpegs, hint: hint)
    }

    /// "Fix with AI": sends the tray's current items and the person's instruction; returns the updated items.
    func refineMeal(items: [MealItemBody], instruction: String) async throws -> MealPhotosAnalysis {
        try await api.refineMeal(RefineMealBody(items: items, instruction: instruction))
    }

    func parseNutritionLabel(ocrText: String, productName: String? = nil) async throws -> BarcodeLookupResponse {
        try await api.parseNutritionLabel(ocrText: ocrText, productName: productName)
    }

    /// Quiet refresh of the frequent-meals list (keeps the old list when the call fails).
    func refreshFrequentMeals(limit: Int = 8) async {
        guard session?.role == .trainee else { return }
        if let list = try? await api.frequentMeals(limit: limit) { frequentMeals = list }
    }

    func lookupBarcode(_ code: String) async throws -> BarcodeLookupResponse {
        try await api.lookupBarcode(code)
    }

    nonisolated static func analysisJPEG(_ image: UIImage) -> Data? {
        let maxSide: CGFloat = 1024
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > 0 else { return nil }
        let factor = min(1, maxSide / longest)
        let target = CGSize(width: max(1, (size.width * factor).rounded()), height: max(1, (size.height * factor).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let redrawn = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        var quality: CGFloat = 0.7
        var data = redrawn.jpegData(compressionQuality: quality)
        while let current = data, current.count > 250 * 1024, quality > 0.35 {
            quality -= 0.1
            data = redrawn.jpegData(compressionQuality: quality)
        }
        return data
    }

    /// Fetches read-only meal summary (`GET /trainee/meals/summary?period=day|week|month&tz=...`).
    func fetchMealSummary(period: String) async -> MealSummaryResponse? {
        try? await api.traineeMealSummary(period: period)
    }

    /// Uploads a meal photo (`POST /trainee/meals/photo`) and runs AI analysis (`POST /trainee/meals/analyze`).
    /// If upload or analysis fails (or returns unclear/null), returns whatever succeeded without throwing.
    func uploadAndAnalyzeMealPhoto(_ photo: UIImage) async -> (photoUrl: String?, analysis: MealAnalyzeResponse?) {
        let jpeg = await Task.detached(priority: .userInitiated) {
            CoachImageEncoder.jpegData(from: photo)
        }.value
        guard let jpeg, jpeg.count <= 5 * 1024 * 1024 else {
            return (nil, nil)
        }
        guard let upload = try? await api.uploadMealPhoto(fileData: jpeg) else {
            return (nil, nil)
        }
        if let key = TTMealPhoto.resolvedURL(upload.photoUrl) {
            Task { await TTRemoteImageCache.shared.store(photo, for: key) }
        }
        let analysis = try? await api.analyzeMealPhoto(photoUrl: upload.photoUrl)
        return (upload.photoUrl, analysis)
    }

    /// Deletes one of the trainee's own meals (`DELETE /trainee/meals/{id}`). Throws on failure; the list is untouched then.
    func deleteMeal(_ meal: Meal) async throws {
        try await api.deleteMeal(id: meal.id)
        meals.removeAll { $0.id == meal.id }
        macrosByKey.removeValue(forKey: macroKey(meal.traineeId, on: meal.eatenAt))
        // A plan slot may have been un-logged: take the server's completed list again.
        if meal.mealPlanSlotId != nil { Task { await loadActiveTraineeMealPlan() } }
    }

    /// PATCH /trainee/meals/{id}. Throws on failure; the local list is updated from the server's answer.
    @discardableResult
    func updateMeal(_ meal: Meal, changes: UpdateMealBody) async throws -> Meal {
        let updated = try await api.updateMeal(id: meal.id, body: changes)
        var local = meal
        if let updated {
            local = updated
        } else {
            if let v = changes.eatenAt { local.eatenAt = v }
            if let v = changes.portionGrams { local.portionGrams = v }
            if let v = changes.macros { local.macros = v }
            if let v = changes.status { local.status = v }
            if let v = changes.detail { local.detail = v }
            if let v = changes.name { local.name = v }
            if let v = changes.kind { local.kind = v }
            if let v = changes.items { local.items = v.map(AnalyzedMealItem.init(body:)) }
            if let v = changes.photoUrl { local.photoUrl = v }
        }
        // The server's answer may not echo the foods back: keep the ones just saved.
        if local.items == nil || (changes.items != nil && updated?.items == nil), let v = changes.items {
            local.items = v.map(AnalyzedMealItem.init(body:))
        }
        upsert(local)
        macrosByKey.removeValue(forKey: macroKey(meal.traineeId, on: meal.eatenAt))
        macrosByKey.removeValue(forKey: macroKey(local.traineeId, on: local.eatenAt))
        return local
    }

    /// Saves the daily calorie goal on the server (PATCH /me/trainee) and updates the local profile.
    func saveDailyCalorieTarget(_ value: Int) async throws {
        let updated = try await api.updateDailyCalorieTarget(value)
        if var trainee = currentTrainee {
            trainee.dailyCalorieTarget = updated?.dailyCalorieTarget ?? value
            upsert(trainee)
        }
    }

    /// Local calorie goal update for the nutrition home slider.
    func updateDailyCalorieTarget(_ value: Int) {
        guard var trainee = currentTrainee else { return }
        trainee.dailyCalorieTarget = max(1200, min(value, 5000))
        upsert(trainee)
    }

    func meals(for traineeId: String, on date: Date) -> [Meal] {
        meals.filter { $0.traineeId == traineeId && Calendar.current.isDate($0.eatenAt, inSameDayAs: date) }
            .sorted { $0.eatenAt > $1.eatenAt }
    }

    func dailyMacros(for traineeId: String, on date: Date) -> MacroEstimate {
        if let cached = macrosByKey[macroKey(traineeId, on: date)] {
            return cached
        }
        // Planned entries (later today) are not eaten yet.
        return meals(for: traineeId, on: date).filter { !$0.isPlanned }.reduce(MacroEstimate(calories: 0, protein: 0, carbs: 0, fat: 0)) { partial, meal in
            MacroEstimate(
                calories: partial.calories + meal.macros.calories,
                protein: partial.protein + meal.macros.protein,
                carbs: partial.carbs + meal.macros.carbs,
                fat: partial.fat + meal.macros.fat
            )
        }
    }

    func lookupFood(query: String) -> FoodKnowledge? {
        let needle = query.lowercased()
        guard !needle.isEmpty else { return nil }
        return foodCatalog.first { item in
            item.name.lowercased().contains(needle) || item.keywords.contains { $0.contains(needle) || needle.contains($0) }
        }
    }

    func searchFood(query: String) async -> FoodKnowledge? {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return lookupFood(query: query) }
        if let remote = try? await api.lookupFood(query: query) {
            if !foodCatalog.contains(where: { $0.name == remote.name }) {
                foodCatalog.insert(remote, at: 0)
            }
            return remote
        }
        return lookupFood(query: query)
    }

    /// Returns whether the day's meals loaded (callers may ignore it). Errors are still swallowed as before.
    @discardableResult
    func refreshDay(for traineeId: String, on date: Date, failFast: Bool = false) async -> Bool {
        let api = failFast ? launchAPI : self.api
        do {
            if session?.role == .trainer {
                let remoteMeals = try await api.trainerMeals(traineeId: traineeId, on: date)
                replaceMeals(remoteMeals, traineeId: traineeId, on: date)
                if let macros = try? await api.trainerMacros(traineeId: traineeId, on: date) {
                    macrosByKey[macroKey(traineeId, on: date)] = macros
                }
            } else if currentTrainee?.id == traineeId {
                let cal = Calendar.current
                let dayStart = cal.startOfDay(for: date)
                let dayEnd = (cal.date(byAdding: .day, value: 1, to: dayStart) ?? date).addingTimeInterval(-0.001)
                let remoteMeals = try await api.traineeMeals(from: dayStart, to: dayEnd)
                replaceMeals(remoteMeals, traineeId: traineeId, window: dayStart...dayEnd)
                if let macros = try? await api.traineeMacros(on: date) {
                    macrosByKey[macroKey(traineeId, on: date)] = macros
                }
            }
            scheduleSaveOfflineSnapshot()
            return true
        } catch {
            if let error = error as? AppError, error == .unauthorized {
                clearLocalSession()
            }
            return false
        }
    }
}
