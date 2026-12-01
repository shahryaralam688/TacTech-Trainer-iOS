import Foundation
import SwiftUI

// MARK: - Coach-designed meal plans (matches app/schemas/common.py + requests.py on the backend)

/// Display + storage values of `slotType` (the backend keeps a free string, max 32 characters).
enum MealSlotType: String, CaseIterable, Identifiable {
    case breakfast, lunch, snack, dinner
    case preWorkout = "pre_workout"
    case postWorkout = "post_workout"
    case supplements
    case custom

    var id: String { rawValue }

    init(raw: String) { self = MealSlotType(rawValue: raw) ?? .custom }

    var title: String {
        switch self {
        case .breakfast: String(localized: "Breakfast")
        case .lunch: String(localized: "Lunch")
        case .snack: String(localized: "Snack")
        case .dinner: String(localized: "Dinner")
        case .preWorkout: String(localized: "Pre-Workout")
        case .postWorkout: String(localized: "Post-Workout")
        case .supplements: String(localized: "Supplements")
        case .custom: String(localized: "Custom")
        }
    }

    var symbol: String {
        switch self {
        case .breakfast: "sunrise.fill"
        case .lunch: "sun.max.fill"
        case .snack: "carrot.fill"
        case .dinner: "moon.stars.fill"
        case .preWorkout: "bolt.fill"
        case .postWorkout: "figure.cooldown"
        case .supplements: "pills.fill"
        case .custom: "fork.knife"
        }
    }

    /// The slots a new plan starts with.
    static let starter: [MealSlotType] = [.breakfast, .lunch, .preWorkout, .dinner, .supplements]
    /// What the "+ Add Slot" menu offers.
    static let addable: [MealSlotType] = [.breakfast, .lunch, .snack, .preWorkout, .postWorkout, .dinner, .supplements, .custom]
}

/// `goalTag` values (backend default: "maintenance").
enum MealGoalTag: String, CaseIterable, Identifiable {
    case fatLoss = "fat_loss"
    case leanBulk = "lean_bulk"
    case maintenance
    case recomp

    var id: String { rawValue }

    init(raw: String) { self = MealGoalTag(rawValue: raw) ?? .maintenance }

    var title: String {
        switch self {
        case .fatLoss: String(localized: "Fat Loss")
        case .leanBulk: String(localized: "Lean Bulk")
        case .maintenance: String(localized: "Maintenance")
        case .recomp: String(localized: "Recomp")
        }
    }

    var symbol: String {
        switch self {
        case .fatLoss: "flame.fill"
        case .leanBulk: "arrow.up.right.circle.fill"
        case .maintenance: "equal.circle.fill"
        case .recomp: "arrow.triangle.2.circlepath"
        }
    }
}

/// `itemKind` values.
enum MealItemKind: String {
    case food
    case supplement
}

struct MealPlanItem: Codable, Identifiable, Hashable {
    var id: String
    var slotId: String
    var foodReferenceId: String?
    var itemKind: String
    var name: String
    var quantity: Double
    var unit: String
    var kcal: Int
    var proteinG: Double
    var carbsG: Double
    var fatG: Double
    var timingNote: String?
    var swapNote: String?
    var sortOrder: Int
}

struct MealPlanSlot: Codable, Identifiable, Hashable {
    var id: String
    var planId: String
    var slotType: String
    var title: String
    var scheduledTime: String?
    var sortOrder: Int
    var notes: String?
    var items: [MealPlanItem]

    var type: MealSlotType { MealSlotType(raw: slotType) }
}

/// `MealPlanOut` — the full plan.
struct MealPlanDetail: Codable, Identifiable, Hashable {
    var id: String
    var trainerId: String
    var title: String
    var goalTag: String
    var targetKcal: Int?
    var targetProteinG: Double?
    var targetCarbsG: Double?
    var targetFatG: Double?
    var waterLiters: Double
    var coachNotes: String?
    var isArchived: Bool
    var createdAt: Date
    var updatedAt: Date
    var slots: [MealPlanSlot]

    var goal: MealGoalTag { MealGoalTag(raw: goalTag) }

    /// Daily totals worked out from the foods (the stored targets are written from the same sums).
    var totals: MealPlanMacros {
        slots.flatMap(\.items).reduce(MealPlanMacros()) { acc, item in
            MealPlanMacros(kcal: acc.kcal + item.kcal, protein: acc.protein + item.proteinG, carbs: acc.carbs + item.carbsG, fat: acc.fat + item.fatG)
        }
    }
}

/// `MealPlanSummaryOut` — list rows: targets plus `assignedCount` / `slotCount` (no per-plan detail fetch needed).
struct MealPlanSummary: Codable, Identifiable, Hashable {
    var id: String
    var trainerId: String
    var title: String
    var goalTag: String
    var targetKcal: Int?
    var targetProteinG: Double?
    var targetCarbsG: Double?
    var targetFatG: Double?
    var assignedCount: Int?
    var slotCount: Int?
    var isArchived: Bool
    var createdAt: Date
    var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id, trainerId, title, goalTag, targetKcal, targetProteinG, targetCarbsG, targetFatG
        case assignedCount, slotCount, isArchived, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        trainerId = try c.decode(String.self, forKey: .trainerId)
        title = try c.decode(String.self, forKey: .title)
        goalTag = try c.decode(String.self, forKey: .goalTag)
        targetKcal = try c.decodeIfPresent(Int.self, forKey: .targetKcal)
        targetProteinG = try c.decodeIfPresent(Double.self, forKey: .targetProteinG)
        targetCarbsG = try c.decodeIfPresent(Double.self, forKey: .targetCarbsG)
        targetFatG = try c.decodeIfPresent(Double.self, forKey: .targetFatG)
        assignedCount = try c.decodeIfPresent(Int.self, forKey: .assignedCount)
        slotCount = try c.decodeIfPresent(Int.self, forKey: .slotCount)
        isArchived = try c.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
    }

    var goal: MealGoalTag { MealGoalTag(raw: goalTag) }

    var macros: MealPlanMacros {
        MealPlanMacros(kcal: targetKcal ?? 0, protein: targetProteinG ?? 0, carbs: targetCarbsG ?? 0, fat: targetFatG ?? 0)
    }
}

/// `MealPlanAssignmentOut`.
struct MealPlanAssignment: Codable, Identifiable, Hashable {
    var id: String
    var planId: String
    var trainerId: String
    var traineeId: String
    var startDate: String
    var isActive: Bool
    var customNotes: String?
    var assignedAt: Date
    var plan: MealPlanDetail?
}

/// `TraineeMealPlanOut` — `GET /meal-plans/my/active`.
struct TraineeMealPlanResponse: Codable, Hashable {
    var assignmentId: String
    var plan: MealPlanDetail
    /// Slots the trainee logged on the requested day (older servers omit it).
    var completedSlotIds: [String]?
}

/// kcal + macros, used for the live summary bar and the plan cards.
struct MealPlanMacros: Hashable {
    var kcal: Int = 0
    var protein: Double = 0
    var carbs: Double = 0
    var fat: Double = 0

    /// "2,100 kcal · P 165g · C 210g · F 60g"
    var summaryLine: String {
        func g(_ v: Double) -> String { "\(Int(v.rounded()))g" }
        return "\(kcal.formatted()) kcal · P \(g(protein)) · C \(g(carbs)) · F \(g(fat))"
    }
}

/// `FoodSearchItemOut` — `GET /foods/search` (foods and supplements, values per 100 g and for the default serving).
struct FoodSearchResult: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var category: String
    /// "food" | "supplement"
    var itemKind: String
    var defaultServingG: Double
    var servingUnit: String
    var kcalPer100g: Double
    var proteinPer100g: Double
    var carbsPer100g: Double
    var fatPer100g: Double
    var defaultKcal: Int
    var defaultProteinG: Double
    var defaultCarbsG: Double
    var defaultFatG: Double

    var isSupplement: Bool { itemKind == "supplement" }

    /// Offline fallback: a catalog food that ships with the app (per 100 g).
    init(local food: FoodKnowledge) {
        id = "local-\(food.name.lowercased())"
        name = food.name
        category = "food"
        itemKind = "food"
        defaultServingG = 100
        servingUnit = "g"
        kcalPer100g = Double(food.per100g.calories)
        proteinPer100g = food.per100g.protein
        carbsPer100g = food.per100g.carbs
        fatPer100g = food.per100g.fat
        defaultKcal = food.per100g.calories
        defaultProteinG = food.per100g.protein
        defaultCarbsG = food.per100g.carbs
        defaultFatG = food.per100g.fat
    }
}

struct FoodSearchResponse: Codable {
    var items: [FoodSearchResult]?
}

/// How a logged slot compares with what the coach planned (same rule as the backend's `matchStatus`).
enum MealPlanMatchStatus: String, Codable, Hashable {
    case onPlan = "on_plan"
    case modified
    case offPlan = "off_plan"

    static func evaluate(loggedKcal: Int, loggedProtein: Double, plannedKcal: Int, plannedProtein: Double) -> MealPlanMatchStatus {
        if plannedKcal <= 0 { return .onPlan }
        let kcalDiff = abs(Double(loggedKcal - plannedKcal)) / Double(plannedKcal)
        let proteinOK = plannedProtein < 10 || loggedProtein >= plannedProtein * 0.80
        if kcalDiff <= 0.15 && proteinOK { return .onPlan }
        if kcalDiff <= 0.35 { return .modified }
        return .offPlan
    }

    var title: String {
        switch self {
        case .onPlan: String(localized: "On Plan")
        case .modified: String(localized: "Modified")
        case .offPlan: String(localized: "Off Plan")
        }
    }

    var symbol: String {
        switch self {
        case .onPlan: "checkmark.circle.fill"
        case .modified: "slider.horizontal.3"
        case .offPlan: "arrow.triangle.swap"
        }
    }

    /// Calm tints: #DCFCE7 / #15803D, #FEF3C7 / #B45309, #FFEDD5 / #C2410C.
    var background: Color {
        switch self {
        case .onPlan: Color(red: 220 / 255, green: 252 / 255, blue: 231 / 255)
        case .modified: Color(red: 254 / 255, green: 243 / 255, blue: 199 / 255)
        case .offPlan: Color(red: 255 / 255, green: 237 / 255, blue: 213 / 255)
        }
    }

    var foreground: Color {
        switch self {
        case .onPlan: Color(red: 21 / 255, green: 128 / 255, blue: 61 / 255)
        case .modified: Color(red: 180 / 255, green: 83 / 255, blue: 9 / 255)
        case .offPlan: Color(red: 194 / 255, green: 65 / 255, blue: 12 / 255)
        }
    }
}

/// One logged slot in the adherence response (`slotLogs`).
struct SlotAdherenceLog: Codable, Identifiable, Hashable {
    var slotId: String
    var mealId: String
    var loggedKcal: Int
    var loggedProteinG: Double
    var plannedKcal: Int
    var plannedProteinG: Double
    var matchStatus: MealPlanMatchStatus
    var photoUrl: String?

    var id: String { slotId }
}

extension MealPlanSlot {
    /// What the coach planned for this slot (sum of its items).
    var plannedKcal: Int { items.reduce(0) { $0 + $1.kcal } }
    var plannedProtein: Double { items.reduce(0) { $0 + $1.proteinG } }
}

/// `MealPlanAdherenceOut` — `GET /trainer/trainees/{id}/meal-plan-adherence` (trainer only).
struct MealPlanAdherenceResponse: Codable, Hashable {
    var plan: MealPlanDetail?
    var date: String
    var completedSlotIds: [String]
    var loggedKcal: Int
    var loggedProteinG: Double
    var loggedCarbsG: Double
    var loggedFatG: Double
    /// Per logged slot: totals, match status and the meal photo (older servers omit it).
    var slotLogs: [SlotAdherenceLog]? = nil
}

// MARK: Request bodies (camelCase; the backend also accepts snake_case)

struct MealPlanItemBody: Encodable {
    var foodReferenceId: String?
    var itemKind: String
    var name: String
    var quantity: Double
    var unit: String
    var kcal: Int
    var proteinG: Double
    var carbsG: Double
    var fatG: Double
    var timingNote: String?
    var swapNote: String?
    var sortOrder: Int
}

struct MealPlanSlotBody: Encodable {
    var slotType: String
    var title: String
    var scheduledTime: String?
    var sortOrder: Int
    var notes: String?
    var items: [MealPlanItemBody]
}

struct CreateMealPlanBody: Encodable {
    var title: String
    var goalTag: String
    var targetKcal: Int?
    var targetProteinG: Double?
    var targetCarbsG: Double?
    var targetFatG: Double?
    var waterLiters: Double
    var coachNotes: String?
    var slots: [MealPlanSlotBody]
}

struct UpdateMealPlanBody: Encodable {
    var title: String?
    var goalTag: String?
    var targetKcal: Int?
    var targetProteinG: Double?
    var targetCarbsG: Double?
    var targetFatG: Double?
    var waterLiters: Double?
    var coachNotes: String?
    var isArchived: Bool?
    var slots: [MealPlanSlotBody]?
}

struct AssignMealPlanBody: Encodable {
    var traineeId: String
    /// YYYY-MM-DD
    var startDate: String
    var customNotes: String?
    /// Also set the trainee's daily calorie goal to the plan's `targetKcal`.
    var syncMacroTargets: Bool = false
}

struct DeactivateMealPlanBody: Encodable {
    var traineeId: String
}
