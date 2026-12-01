import AVFoundation
import Charts
import ImageIO
import PhotosUI
import SwiftUI
import Vision

// MARK: - Goal sheet

struct NutritionGoalContent: View {
    @Environment(AppStore.self) private var store
    let close: (_ after: (() -> Void)?) -> Void
    let onSaved: (TTToastMessage) -> Void

    @State private var value = 2100
    @State private var saving = false
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Daily calorie goal")
                .font(TTFont.workSans(20, weight: .bold)).foregroundStyle(TTColor.ink)
                .accessibilityAddTraits(.isHeader)
            Text("Changing it updates your ring and what is left.")
                .font(TTFont.body(14)).foregroundStyle(NutStyle.mute)
                .padding(.top, 2).padding(.bottom, 10)
            HStack(spacing: 18) {
                roundButton("−", label: "Lower by 50") { value = max(1200, value - 50) }
                Text("\(value) kcal")
                    .font(TTFont.workSans(34, weight: .semibold))
                    .monospacedDigit()
                    .frame(minWidth: 130)
                    .minimumScaleFactor(0.7)
                roundButton("+", label: "Raise by 50") { value = min(4000, value + 50) }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            if let errorText {
                Text(verbatim: errorText).font(TTFont.body(13)).foregroundStyle(NutStyle.danger).padding(.bottom, 4)
            }
            nutPanelButton("Save goal", style: .primary, loading: saving) { save() }
                .disabled(saving)
            nutPanelButton("Cancel", style: .ghost) { close(nil) }
                .disabled(saving)
        }
        .onAppear { value = (store.currentTrainee?.dailyCalorieTarget ?? 0) > 0 ? (store.currentTrainee?.dailyCalorieTarget ?? 2100) : 2100 }
    }

    private func roundButton(_ glyph: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: glyph).font(TTFont.workSans(26, weight: .regular))
                .foregroundStyle(TTColor.ink)
                .frame(width: 52, height: 52)
                .overlay(Circle().stroke(Color(red: 212 / 255, green: 212 / 255, blue: 216 / 255), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func save() {
        guard !saving else { return }
        saving = true
        errorText = nil
        let target = value
        Task {
            do {
                try await store.saveDailyCalorieTarget(target)
                saving = false
                close {
                    onSaved(TTToastMessage(text: String(format: String(localized: "Goal saved: %lld kcal"), target), style: .success))
                }
            } catch {
                saving = false
                errorText = error.localizedDescription.isEmpty ? String(localized: "Couldn’t save goal") : error.localizedDescription
            }
        }
    }
}

/// Size steps. The stored `detail` always uses these English tokens so an edit can rebuild the options.
struct NutSize {
    let token: String
    let title: LocalizedStringKey
    let factor: Double
    static let piece = [
        NutSize(token: "Small", title: "Small", factor: 0.85),
        NutSize(token: "Medium", title: "Medium", factor: 1),
        NutSize(token: "Large", title: "Large", factor: 1.15)
    ]
    static let plate = [
        NutSize(token: "Small", title: "Small", factor: 0.75),
        NutSize(token: "Regular", title: "Regular", factor: 1),
        NutSize(token: "Large", title: "Large", factor: 1.3)
    ]
}

struct NutDraft {
    var name: String
    var kind: NutKind
    var mealType: TTMealType
    var notes = ""
    /// Per gram (or ml) values the portion is multiplied with.
    var perUnit: (kcal: Double, p: Double, c: Double, f: Double)
    var status: String        // "eaten" | "planned"
    var time: Date
    var timeTouched = false
    var isCustom = false
    var customKcal = ""
    var customProtein = ""
    var customCarbs = ""
    var customFat = ""
    // drink
    var ml: Double = 250
    // piece
    var count = 1
    // piece / plate size index; nil = keep `storedPortion` (an old entry whose detail can't be read)
    var size: Int? = nil
    var storedPortion: Double?

    // TODO: the backend has no grams-per-piece or grams-per-plate. A medium piece is treated as 100 g and a regular
    // plate as 250 g (the sizes then scale that). A drink is treated as 1 ml = 1 g.
    static let pieceBase = 100.0
    static let plateBase = 250.0

    var portion: Double {
        switch kind {
        case .drink: return ml
        case .piece:
            guard let size else { return storedPortion ?? Self.pieceBase }
            return Double(count) * NutSize.piece[size].factor * Self.pieceBase
        case .plate:
            guard let size else { return storedPortion ?? Self.plateBase }
            return NutSize.plate[size].factor * Self.plateBase
        }
    }

    var detail: String {
        switch kind {
        case .drink: return "\(Int(ml)) ml"
        case .piece:
            guard let size else { return "\(Int(portion.rounded())) g" }
            return "\(count) × \(NutSize.piece[size].token)"
        case .plate:
            guard let size else { return "\(Int(portion.rounded())) g" }
            return "\(NutSize.plate[size].token) portion"
        }
    }

    /// A custom food uses the calories and macros the person typed; empty stays 0 ("— kcal", not counted).
    var macros: MacroEstimate {
        if isCustom {
            return MacroEstimate(
                calories: Int(customKcal.trimmingCharacters(in: .whitespaces)) ?? 0,
                protein: Double(customProtein.trimmingCharacters(in: .whitespaces)) ?? 0,
                carbs: Double(customCarbs.trimmingCharacters(in: .whitespaces)) ?? 0,
                fat: Double(customFat.trimmingCharacters(in: .whitespaces)) ?? 0
            )
        }
        let g = portion
        return MacroEstimate(
            calories: Int((perUnit.kcal * g).rounded()),
            protein: (perUnit.p * g * 10).rounded() / 10,
            carbs: (perUnit.c * g * 10).rounded() / 10,
            fat: (perUnit.f * g * 10).rounded() / 10
        )
    }

    static func new(
        name: String,
        kind: NutKind,
        mealType: TTMealType? = nil,
        perUnit: (kcal: Double, p: Double, c: Double, f: Double),
        custom: Bool,
        time: Date
    ) -> NutDraft {
        var d = NutDraft(
            name: name,
            kind: kind,
            mealType: mealType ?? TTMealType.suggested(at: time),
            perUnit: perUnit,
            status: "eaten",
            time: time,
            isCustom: custom
        )
        d.size = kind == .piece ? 1 : (kind == .plate ? 1 : nil)
        return d
    }

    /// Rebuilds the options of a saved entry from its kind and detail.
    static func from(meal: Meal) -> NutDraft {
        let g = max(meal.portionGrams, 1)
        let kind = NutKind(rawValue: meal.kind ?? "") ?? NutKind.infer(name: meal.name)
        let mealType = TTMealType(rawValue: meal.mealType ?? "") ?? TTMealType.suggested(at: meal.eatenAt)
        var d = NutDraft(
            name: meal.name, kind: kind, mealType: mealType, notes: meal.notes ?? "",
            perUnit: (Double(meal.macros.calories) / g, meal.macros.protein / g, meal.macros.carbs / g, meal.macros.fat / g),
            status: meal.isPlanned ? "planned" : "eaten", time: meal.eatenAt,
            isCustom: meal.source == "custom"
        )
        if d.isCustom {
            if meal.macros.calories > 0 { d.customKcal = String(meal.macros.calories) }
            if meal.macros.protein > 0 { d.customProtein = Self.formatMacroInput(meal.macros.protein) }
            if meal.macros.carbs > 0 { d.customCarbs = Self.formatMacroInput(meal.macros.carbs) }
            if meal.macros.fat > 0 { d.customFat = Self.formatMacroInput(meal.macros.fat) }
        }
        let detail = meal.detail ?? ""
        switch kind {
        case .drink:
            d.ml = meal.portionGrams > 0 ? meal.portionGrams : 250
            if let n = Int(detail.split(separator: " ").first ?? ""), detail.hasSuffix("ml") || detail.hasSuffix("g") { d.ml = Double(n) }
        case .piece:
            let parts = detail.components(separatedBy: " × ")
            if parts.count == 2, let n = Int(parts[0]), (1...6).contains(n),
               let i = NutSize.piece.firstIndex(where: { $0.token == parts[1] }) {
                d.count = n; d.size = i
            } else { d.storedPortion = meal.portionGrams > 0 ? meal.portionGrams : nil }
        case .plate:
            if detail.hasSuffix(" portion"),
               let i = NutSize.plate.firstIndex(where: { $0.token == String(detail.dropLast(" portion".count)) }) {
                d.size = i
            } else { d.storedPortion = meal.portionGrams > 0 ? meal.portionGrams : nil }
        }
        return d
    }

    private static func formatMacroInput(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}

struct NutritionEntryContent: View {
    @Environment(AppStore.self) private var store
    let editing: Meal?
    var initialPhoto: UIImage? = nil
    var initialFood: FoodKnowledge? = nil
    var initialQuery: String? = nil
    let close: (_ after: (() -> Void)?) -> Void
    let onSaved: (TTToastMessage) -> Void
    let onDelete: (Meal) -> Void

    @State private var query = ""
    @State private var remote: FoodKnowledge?
    @State private var searchTask: Task<Void, Never>?
    @State private var draft: NutDraft?
    /// A frequent meal with its foods opens the Meal Tray directly.
    @State private var trayItems: [NutTrayItem]?
    @State private var activePhoto: UIImage?
    @State private var photoCategory: NutPhotoCategory = .meal
    @State private var showRetakeCamera = false
    @State private var showRetakeLibrary = false
    @State private var retakeLibraryItem: PhotosPickerItem?
    @State private var saving = false
    @State private var errorText: String?
    /// The row whose "+" quick-log is saving right now (spinner; other "+" buttons wait).
    @State private var quickLogKey: String?
    /// Empty search: "My Foods" (saved + frequent) or "Recent".
    @State private var foodsTab: FoodsTab = .mine
    /// Scan / Library: only the system camera or picker is presented; the photo then continues in this same sheet.
    @State private var showScanCamera = false
    @State private var scanCameraImage: UIImage?
    @State private var showScanLibrary = false
    @State private var scanLibraryItem: PhotosPickerItem?
    @State private var capturePhoto: UIImage?
    @State private var captureToken = UUID()
    /// A slot of the coach's plan, opened from the "Coach's Plan" tab (pre-filled tray, in this same sheet).
    @State private var planSlotTarget: MealPlanSlot?
    /// Set when that slot was already logged (edit mode).
    @State private var planSlotMeal: Meal?
    /// True once the person picked a tab; the default tab no longer changes by itself.
    @State private var pickedTab = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The create / edit custom food form, shown inside this sheet (never a separate flow).
    @State private var showCustomForm = false
    @State private var customEditing: SavedCustomFood?
    @State private var customPrefill = ""
    @FocusState private var searchFocused: Bool

    private enum FoodsTab { case coach, mine, recent }

    /// Time the sheet opened ("Now"). Eaten entries can't be later; planned entries start after it.
    @State private var now = Date()

    private var stepKey: String {
        if trayItems != nil { return "tray" }
        if capturePhoto != nil { return "capture" }
        if planSlotTarget != nil { return "plan" }
        if showCustomForm { return "custom" }
        return draft == nil ? "choose" : "details"
    }

    private var stepTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985))
    }

    var body: some View {
        Group {
            if let trayItems {
                NutMealTrayContent(items: trayItems, mealTag: nil, source: "log", heroPhoto: nil, close: close, onSaved: onSaved)
                .transition(stepTransition)
            } else if let capturePhoto {
                // Scan / Library result: Add photos → Review your meal, in this same sheet.
                NutCaptureContent(
                    firstPhoto: capturePhoto,
                    close: close,
                    onSaved: onSaved,
                    onSearch: { self.capturePhoto = nil },
                    onBack: { self.capturePhoto = nil }
                )
                .id(captureToken)
                .transition(stepTransition)
            } else if let planSlotTarget {
                NutMealTrayContent.forPlanSlot(
                    planSlotTarget, existingMeal: planSlotMeal, close: close, onSaved: onSaved,
                    onDelete: { meal in
                        Task {
                            try? await store.deleteMeal(meal)
                            await store.loadActiveTraineeMealPlan()
                            NotificationCenter.default.post(name: .ttMealSaved, object: nil)
                        }
                    },
                    onBack: { self.planSlotTarget = nil; self.planSlotMeal = nil }
                )
                .id(planSlotTarget.id)
                .transition(stepTransition)
            } else if showCustomForm {
                NutCustomFoodContent(
                    editing: customEditing, prefillName: customPrefill,
                    close: close, onSaved: onSaved,
                    onCancel: { showCustomForm = false },
                    onDone: { showCustomForm = false; foodsTab = .mine; query = "" }
                )
                .transition(stepTransition)
            } else if draft == nil {
                chooser
                    .transition(stepTransition)
            } else {
                details
                    .transition(stepTransition)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .easeInOut(duration: 0.25), value: stepKey)
        .fullScreenCover(isPresented: $showScanCamera) {
            CameraImagePicker(image: $scanCameraImage).ignoresSafeArea()
        }
        .photosPicker(isPresented: $showScanLibrary, selection: $scanLibraryItem, matching: .images)
        .onChange(of: scanCameraImage) { _, image in
            guard let image else { return }
            scanCameraImage = nil
            startCapture(with: image)
        }
        .onChange(of: scanLibraryItem) { _, item in
            guard let item else { return }
            Task {
                defer { scanLibraryItem = nil }
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    startCapture(with: image)
                }
            }
        }
        .onChange(of: store.activeTraineeMealPlan?.plan.id) { _, _ in applyDefaultTab() }
        .onAppear {
            now = Date()
            applyDefaultTab()
            if activePhoto == nil { activePhoto = initialPhoto }
            if let editing, draft == nil {
                draft = NutDraft.from(meal: editing)
            } else if let initialFood, draft == nil {
                pick(Self.option(from: initialFood))
            } else if let initialQuery, query.isEmpty {
                query = initialQuery
            }
        }
        .sheet(isPresented: $showRetakeCamera) {
            CameraImagePicker(image: $activePhoto)
                .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showRetakeLibrary, selection: $retakeLibraryItem, matching: .images)
        .onChange(of: retakeLibraryItem) { _, item in
            guard let item else { return }
            Task {
                defer { retakeLibraryItem = nil }
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    activePhoto = image
                }
            }
        }
    }

    // MARK: Step 1 — choose

    private struct Option: Identifiable {
        let id: String
        let name: String
        let perUnit: (kcal: Double, p: Double, c: Double, f: Double)
        let kind: NutKind
        let subtitle: String
        var custom = false
    }

    private var options: [Option] {
        let t = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var foods = store.foodCatalog
        if let remote, !foods.contains(where: { $0.name == remote.name }) { foods.insert(remote, at: 0) }
        if t.isEmpty {
            // Recent: the trainee's own latest entries (real per-gram values), then nothing invented.
            var seen = Set<String>()
            var out: [Option] = []
            for m in store.meals.sorted(by: { $0.eatenAt > $1.eatenAt }) where m.traineeId == store.currentTrainee?.id && m.portionGrams > 0 && m.source != "custom" {
                guard seen.insert(m.name.lowercased()).inserted else { continue }
                out.append(Option(
                    id: "recent-\(m.id)", name: m.name,
                    perUnit: (Double(m.macros.calories) / m.portionGrams, m.macros.protein / m.portionGrams, m.macros.carbs / m.portionGrams, m.macros.fat / m.portionGrams),
                    kind: NutKind(rawValue: m.kind ?? "") ?? NutKind.infer(name: m.name),
                    subtitle: String(format: String(localized: "%lld kcal per 100 g"), Int((Double(m.macros.calories) / m.portionGrams * 100).rounded()))
                ))
                if out.count >= 8 { break }
            }
            if !out.isEmpty { return out }
            return foods.prefix(12).map(Self.option(from:))
        }
        return foods.filter { f in
            f.name.lowercased().contains(t) || f.keywords.contains { $0.lowercased().contains(t) }
        }.map(Self.option(from:))
    }

    private static func option(from f: FoodKnowledge) -> Option {
        Option(
            id: "food-\(f.name)", name: f.name,
            perUnit: (Double(f.per100g.calories) / 100, f.per100g.protein / 100, f.per100g.carbs / 100, f.per100g.fat / 100),
            kind: NutKind.infer(name: f.name, keywords: f.keywords),
            subtitle: String(format: String(localized: "%lld kcal per 100 g"), f.per100g.calories)
        )
    }

    private var chooser: some View {
        let list = options
        let typed = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text("Add food")
                    .font(TTFont.workSans(22, weight: .bold)).foregroundStyle(TTColor.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if editing == nil {
                    Button { startCustomFood(named: "") } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                            Text("Custom").font(TTFont.workSans(13, weight: .semibold))
                        }
                        .foregroundStyle(NutStyle.accentText)
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .background(TTColor.subtleCard)
                        .clipShape(Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add custom food")
                }
            }
            .padding(.bottom, 4)
            if let activePhoto {
                photoBanner(activePhoto)
                    .padding(.bottom, 12)
            }
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(NutStyle.mute)
                        .accessibilityHidden(true)
                    TextField("Search foods…", text: $query)
                        .font(TTFont.body(16))
                        .focused($searchFocused)
                        .submitLabel(.search)
                        .accessibilityLabel("Search foods and drinks")
                    if editing == nil, activePhoto == nil {
                        Button { showScanLibrary = true } label: {
                            Image(systemName: "photo")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(NutStyle.mute)
                                .frame(width: 36, height: 36)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Photo library")
                    }
                }
                .padding(.leading, 14)
                .padding(.trailing, (editing == nil && activePhoto == nil) ? 2 : 14)
                .frame(height: 46)
                .background(TTColor.subtleCard)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                if editing == nil, activePhoto == nil {
                    Button { openScanCamera() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "camera.viewfinder").font(.system(size: 18, weight: .semibold))
                            Text("Scan").font(TTFont.workSans(15, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 46)
                        .background(NutStyle.orange)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Scan food, barcode, or label")
                }
            }
            .padding(.vertical, 4)
                .onChange(of: query) { _, value in
                    remote = nil
                    searchTask?.cancel()
                    let q = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard q.count >= 2 else { return }
                    searchTask = Task {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        guard !Task.isCancelled else { return }
                        let found = await store.searchFood(query: q)
                        if !Task.isCancelled && query.trimmingCharacters(in: .whitespacesAndNewlines) == q {
                            remote = found
                        }
                    }
                }
            if quickLogKey == nil, let errorText {
                Text(verbatim: errorText).font(TTFont.body(13)).foregroundStyle(NutStyle.danger).padding(.top, 6)
            }
            if typed || editing != nil {
                // Searching: matching catalog foods, then the custom food fallback.
                Text("RESULTS")
                    .font(TTFont.workSans(12, weight: .semibold))
                    .tracking(1.4)
                    .foregroundStyle(NutStyle.mute)
                    .padding(.top, 12).padding(.bottom, 6).padding(.horizontal, 2)
                ForEach(Array(list.enumerated()), id: \.element.id) { i, option in
                    chooserRow(name: option.name, subtitle: option.subtitle, kind: option.kind.rawValue, first: i == 0) { pick(option) }
                }
                if editing == nil {
                    let typedName = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    Button { startCustomFood(named: typedName) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus").font(.system(size: 14, weight: .bold))
                            Text(String(format: String(localized: "Add “%@” as custom food"), typedName))
                                .font(TTFont.workSans(15, weight: .semibold)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(NutStyle.accentText)
                        .padding(.horizontal, 4)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, list.isEmpty ? 4 : 0)
                }
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: hasCoachPlan ? 18 : 22) {
                        if hasCoachPlan { foodsTabButton("Coach’s Plan", .coach) }
                        foodsTabButton("My Foods", .mine)
                        foodsTabButton("Recent", .recent)
                        Spacer(minLength: 0)
                    }
                    Rectangle().fill(NutStyle.line).frame(height: 1)
                }
                .padding(.top, 10).padding(.bottom, 4)

                if activeTab == .coach {
                    TraineeMealPlanSection(
                        loggedMealsBySlotId: loggedPlanMeals,
                        onSelectSlot: { slot, meal in
                            searchFocused = false
                            planSlotMeal = meal
                            planSlotTarget = slot
                        },
                        embedded: true
                    )
                } else if activeTab == .mine {
                    NutSavedFoodsContent(
                        close: close, onSaved: onSaved,
                        onEdit: { food in
                            customEditing = food
                            customPrefill = ""
                            showCustomForm = true
                        },
                        onPickCustom: { food in pickSaved(food) },
                        onPickFrequent: { meal in pickFrequent(meal) }
                    )
                } else {
                    if list.first?.id.hasPrefix("recent-") != true {
                        // No history yet: these are catalog suggestions, say so.
                        Text("SUGGESTED")
                            .font(TTFont.workSans(12, weight: .semibold))
                            .tracking(1.4)
                            .foregroundStyle(NutStyle.mute)
                            .padding(.top, 8).padding(.bottom, 6).padding(.horizontal, 2)
                    }
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, option in
                        chooserRow(
                            name: option.name, subtitle: option.subtitle, kind: option.kind.rawValue, first: i == 0,
                            quick: option.id.hasPrefix("recent-") ? { quickLogRecent(option) } : nil,
                            quickBusy: quickLogKey == option.id
                        ) { pick(option) }
                    }
                }
            }
        }
        .onAppear { searchFocused = false }
    }

    private func photoBanner(_ image: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Food photo attached")
                        .font(TTFont.workSans(15, weight: .semibold))
                        .foregroundStyle(TTColor.ink)
                    HStack(spacing: 8) {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button("Retake") { showRetakeCamera = true }
                                .font(TTFont.workSans(12, weight: .semibold))
                                .foregroundStyle(NutStyle.orange)
                                .buttonStyle(.plain)
                        }
                        Button("Library") { showRetakeLibrary = true }
                            .font(TTFont.workSans(12, weight: .semibold))
                            .foregroundStyle(NutStyle.mute)
                            .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                ForEach(NutPhotoCategory.allCases) { cat in
                    let on = photoCategory == cat
                    Button {
                        photoCategory = cat
                    } label: {
                        Text(cat.title)
                            .font(TTFont.workSans(13, weight: .semibold))
                            .foregroundStyle(on ? .white : TTColor.ink)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(on ? NutStyle.orange : Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            nutPanelButton("Continue with photo", style: .primary) {
                continueWithPhoto()
            }
        }
        .padding(12)
        .background(NutStyle.field)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func continueWithPhoto() {
        searchFocused = false
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultName: String
        switch photoCategory {
        case .meal: defaultName = String(localized: "Meal")
        case .snack: defaultName = String(localized: "Snack")
        case .drink: defaultName = String(localized: "Drink")
        }
        let name = typed.isEmpty ? defaultName : typed
        draft = NutDraft.new(
            name: name,
            kind: photoCategory.kind,
            mealType: photoCategory.defaultMealType(at: now),
            perUnit: (0, 0, 0, 0),
            custom: true,
            time: now
        )
    }

    private func frequentSubtitle(_ meal: FrequentMeal) -> String {
        var parts: [String] = []
        if let detail = meal.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty { parts.append(detail) }
        if let count = meal.count { parts.append(String(format: String(localized: "Logged %lld×"), count)) }
        return parts.joined(separator: " · ")
    }

    /// 1-tap repeat: the foods open in the Meal Tray; a meal without foods opens the entry sheet filled in.
    private func pickFrequent(_ m: FrequentMeal) {
        searchFocused = false
        if let items = m.mealItems, !items.isEmpty {
            trayItems = items.map { NutTrayBuilder.item(from: $0) }
            return
        }
        let meal = Meal(
            id: UUID().uuidString, traineeId: store.currentTrainee?.id ?? "", name: m.name, eatenAt: now,
            portionGrams: max(m.portionGrams ?? 0, 1),
            macros: MacroEstimate(calories: Int((m.calories ?? 0).rounded()), protein: m.proteinG ?? 0, carbs: m.carbsG ?? 0, fat: m.fatG ?? 0),
            source: "log", isEstimate: true, status: "eaten", kind: m.kind, detail: m.detail
        )
        draft = NutDraft.from(meal: meal)
    }

    private func chooserRow(
        name: String, subtitle: String, kind: String?, first: Bool, trailing: String? = nil,
        quick: (() -> Void)? = nil, quickBusy: Bool = false, action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 4) {
            Button(action: action) {
                HStack(spacing: 10) {
                    NutTile(name: name, kind: kind, planned: false, hasPhoto: false)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: name).font(TTFont.workSans(15, weight: .semibold)).foregroundStyle(TTColor.ink).lineLimit(1)
                        Text(verbatim: subtitle).font(TTFont.workSans(12, weight: .regular)).foregroundStyle(NutStyle.mute).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let trailing {
                        Text(verbatim: trailing)
                            .font(TTFont.workSans(14, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(TTColor.ink)
                    }
                }
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let quick {
                // One-tap "log this again, now": eaten at the current time. The row itself still opens the editable tray.
                Button(action: quick) {
                    ZStack {
                        if quickBusy {
                            ProgressView().tint(NutStyle.orange)
                        } else {
                            Image(systemName: "plus").font(.system(size: 16, weight: .bold)).foregroundStyle(NutStyle.orange)
                        }
                    }
                    .frame(width: 34, height: 34)
                    .background(NutStyle.orange.opacity(0.12))
                    .clipShape(Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(quickLogKey != nil || saving)
                .accessibilityLabel(Text(String(format: String(localized: "Quick log %@"), name)))
            }
        }
        .overlay(alignment: .top) { if !first { Rectangle().fill(NutStyle.line).frame(height: 1) } }
    }

    // MARK: Quick log (+)

    private func quickLogRecent(_ option: Option) {
        let sourceId = String(option.id.dropFirst("recent-".count))
        guard let src = store.meals.first(where: { $0.id == sourceId }) else { return }
        let meal = Meal(
            id: UUID().uuidString, traineeId: src.traineeId, name: src.name, eatenAt: Date(),
            portionGrams: max(src.portionGrams, 1), macros: src.macros,
            source: "log", isEstimate: src.isEstimate, status: "eaten", kind: src.kind, detail: src.detail
        )
        let bodies = (src.items ?? []).isEmpty ? nil : src.items?.map(\.asBody)
        performQuickLog(key: option.id, meal: meal, items: bodies)
    }

    private func performQuickLog(key: String, meal: Meal, items: [MealItemBody]?) {
        guard quickLogKey == nil, !saving else { return }
        quickLogKey = key
        errorText = nil
        let store = self.store   // the Undo action outlives this view
        Task {
            do {
                let saved = try await store.saveMeal(meal, sendsEatenAt: true, items: items)
                quickLogKey = nil
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                NotificationCenter.default.post(name: .ttMealSaved, object: nil)
                let text = String(format: String(localized: "Added %@"), meal.name)
                let toast = TTToastMessage(
                    text: text,
                    style: .success,
                    action: TTToastAction(title: String(localized: "Undo")) {
                        Task {
                            try? await store.deleteMeal(saved)
                            await store.refreshFrequentMeals()
                            NotificationCenter.default.post(name: .ttMealSaved, object: nil)
                        }
                    }
                )
                close {
                    onSaved(toast)
                    UIAccessibility.post(notification: .announcement, argument: text)
                }
            } catch {
                quickLogKey = nil
                errorText = error.localizedDescription.isEmpty ? String(localized: "Couldn’t save entry") : error.localizedDescription
            }
        }
    }

    private var hasCoachPlan: Bool { store.activeTraineeMealPlan?.plan != nil }

    /// Meal slots of the coach's plan that are not logged yet today.
    private var hasUnloggedCoachSlots: Bool {
        guard let plan = store.activeTraineeMealPlan?.plan else { return false }
        return plan.slots.contains { $0.type != .supplements && !$0.items.isEmpty && !store.isPlanEntryLogged($0.id) }
    }

    /// The tab on screen: "Coach's Plan" only exists while a plan is assigned.
    private var activeTab: FoodsTab { foodsTab == .coach && !hasCoachPlan ? .mine : foodsTab }

    /// Today's eaten meals logged against a coach slot, by slot id (latest wins).
    private var loggedPlanMeals: [String: Meal] {
        guard let traineeId = store.currentTrainee?.id else { return [:] }
        let today = store.meals(for: traineeId, on: Date()).filter { !$0.isPlanned }
        return Dictionary(
            today.compactMap { meal in meal.mealPlanSlotId.map { ($0, meal) } },
            uniquingKeysWith: { a, b in a.eatenAt > b.eatenAt ? a : b }
        )
    }

    /// Default tab: "Coach's Plan" while there is something left to log today, otherwise "My Foods".
    private func applyDefaultTab() {
        guard !pickedTab, editing == nil else { return }
        foodsTab = (hasCoachPlan && hasUnloggedCoachSlots) ? .coach : .mine
    }

    private func startCapture(with image: UIImage) {
        searchFocused = false
        captureToken = UUID()
        capturePhoto = image
    }

    private func openScanCamera() {
        searchFocused = false
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { showScanLibrary = true; return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            showScanCamera = true
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if granted {
                        showScanCamera = true
                    } else {
                        errorText = String(localized: "Camera access is off — choose a photo from your library.")
                        showScanLibrary = true
                    }
                }
            }
        default:
            errorText = String(localized: "Camera access is off — choose a photo from your library.")
            showScanLibrary = true
        }
    }

    /// Opens the create-custom-food form inside this sheet.
    private func startCustomFood(named name: String) {
        searchFocused = false
        customEditing = nil
        customPrefill = name
        showCustomForm = true
    }

    private func foodsTabButton(_ title: LocalizedStringKey, _ value: FoodsTab) -> some View {
        Button { foodsTab = value; pickedTab = true } label: {
            VStack(spacing: 0) {
                Text(title)
                    .font(TTFont.workSans(15, weight: activeTab == value ? .semibold : .medium))
                    .foregroundStyle(activeTab == value ? Color.black : NutStyle.mute)
                    .frame(minHeight: 34)
                Rectangle()
                    .fill(activeTab == value ? NutStyle.orange : Color.clear)
                    .frame(height: 2)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(activeTab == value ? .isSelected : [])
    }

    /// A saved custom food opens the editable details (portion, Ate it / Plan it), scaled from its own numbers.
    private func pickSaved(_ f: SavedCustomFood) {
        let g = max(f.grams, 1)
        pick(Option(
            id: "saved-\(f.id)", name: f.name,
            perUnit: (Double(f.calories) / g, f.protein / g, f.carbs / g, f.fat / g),
            kind: NutKind(rawValue: f.kind) ?? .plate,
            subtitle: f.portionLabel
        ))
    }

    private func pick(_ option: Option) {
        searchFocused = false
        let mealType: TTMealType = activePhoto != nil
            ? photoCategory.defaultMealType(at: now)
            : TTMealType.suggested(at: now)
        draft = NutDraft.new(
            name: option.name,
            kind: option.kind,
            mealType: mealType,
            perUnit: option.perUnit,
            custom: option.custom,
            time: now
        )
    }

    // MARK: Step 2 — details (options follow the kind)

    private var details: some View {
        let d = draft!
        let m = d.macros
        let ate = d.status == "eaten"
        let endOfDay = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: now) ?? now
        return VStack(alignment: .leading, spacing: 0) {
            if editing == nil {
                HStack { TTSheetBackButton { draft = nil }; Spacer() }
                    .padding(.leading, -8)
            }
            HStack(spacing: 12) {
                if let activePhoto {
                    Image(uiImage: activePhoto)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else if let photoUrl = editing?.photoUrl {
                    TTMealPhoto(urlString: photoUrl)
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    NutTile(name: d.name, kind: d.kind.rawValue, planned: false, hasPhoto: false)
                        .scaleEffect(56.0 / 42.0).frame(width: 56, height: 56)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: d.name.isEmpty ? String(localized: "Meal") : d.name)
                        .font(TTFont.workSans(20, weight: .bold))
                        .foregroundStyle(TTColor.ink)
                        .lineLimit(2)
                    Text(editing == nil ? "Chosen by you" : "Editing entry")
                        .font(TTFont.workSans(13, weight: .medium))
                        .foregroundStyle(NutStyle.mute)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 2).padding(.bottom, 4)

            if d.isCustom && editing == nil {
                customNameField
                kindOptions(d)
            }

            switch d.kind {
            case .drink: drinkOptions(d)
            case .piece: pieceOptions(d)
            case .plate: plateOptions(d)
            }

            mealTypeOptions(d)

            if d.isCustom { customNutrition(d) }

            notesField

            estimate(m)

            HStack(spacing: 0) {
                seg("Ate it", on: ate) { setStatus("eaten") }
                seg("Plan it", on: !ate) { setStatus("planned") }
            }
            .padding(3)
            .background(NutStyle.track)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .padding(.vertical, 6)

            HStack {
                Text(verbatim: (sameMinute(d.time, now) ? "\(String(localized: "Now")) · " : "") + d.time.formatted(date: .omitted, time: .shortened))
                    .font(TTFont.workSans(16, weight: .semibold)).monospacedDigit()
                Spacer(minLength: 8)
                HStack(spacing: 12) {
                    roundStep("−", label: "15 minutes earlier") { shiftTime(-15, ate: ate, endOfDay: endOfDay) }
                    roundStep("+", label: "15 minutes later") { shiftTime(15, ate: ate, endOfDay: endOfDay) }
                }
            }
            .padding(.vertical, 6)

            if let errorText {
                Text(verbatim: errorText).font(TTFont.body(13)).foregroundStyle(NutStyle.danger).padding(.top, 4)
            }
            nutPanelButton(saving ? "Saving…" : (editing != nil ? "Save changes" : (ate ? "Save" : "Save plan")), style: .primary, loading: saving) { save() }
                .disabled(saving)
                .padding(.top, 10)
            if let editing {
                nutPanelButton("Delete entry", style: .danger) { close { onDelete(editing) } }
                    .disabled(saving)
            } else {
                nutPanelButton("Cancel", style: .ghost) { close(nil) }
                    .disabled(saving)
            }
        }
    }

    private var customNameField: some View {
        VStack(alignment: .leading, spacing: 0) {
            label("NAME")
            TextField("e.g. Milk, Chicken Bowl, Apple", text: Binding(
                get: { draft?.name ?? "" },
                set: { draft?.name = $0 }
            ))
            .font(TTFont.body(15))
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(NutStyle.field)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func kindOptions(_ d: NutDraft) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            label("TYPE")
            chipRow {
                chip(Text("Meal"), on: d.kind == .plate) {
                    draft?.kind = .plate
                    draft?.size = 1
                }
                chip(Text("Snack"), on: d.kind == .piece) {
                    draft?.kind = .piece
                    draft?.size = 1
                    draft?.mealType = .snack
                }
                chip(Text("Drink"), on: d.kind == .drink) {
                    draft?.kind = .drink
                    draft?.size = nil
                }
            }
        }
    }

    private func mealTypeOptions(_ d: NutDraft) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            label("MEAL")
            chipRow {
                ForEach(TTMealType.allCases) { type in
                    chip(Text(type.title), on: d.mealType == type) {
                        draft?.mealType = type
                    }
                }
            }
        }
    }

    private var notesField: some View {
        VStack(alignment: .leading, spacing: 0) {
            label("NOTES")
            TextField("Optional details (e.g. low-fat milk, homemade)", text: Binding(
                get: { draft?.notes ?? "" },
                set: { draft?.notes = $0 }
            ))
            .font(TTFont.body(14))
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(NutStyle.field)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func drinkOptions(_ d: NutDraft) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            label("AMOUNT")
            chipRow {
                ForEach([("Glass", 250.0), ("Cup", 200.0), ("Bottle", 500.0)], id: \.0) { name, v in
                    chip(Text(LocalizedStringKey(name)) + Text(verbatim: " · \(Int(v)) ml"), on: d.ml == v) { draft?.ml = v }
                }
            }
            HStack(spacing: 12) {
                roundStep("−", label: "Less") { draft?.ml = max(50, d.ml - 50) }
                Text(verbatim: "\(Int(d.ml)) ml")
                    .font(TTFont.workSans(20, weight: .semibold)).monospacedDigit()
                    .frame(minWidth: 96)
                roundStep("+", label: "More") { draft?.ml = min(1000, d.ml + 50) }
            }
            .padding(.vertical, 6)
        }
    }

    private func pieceOptions(_ d: NutDraft) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            label("HOW MANY")
            HStack(spacing: 12) {
                roundStep("−", label: "Fewer") { draft?.count = max(1, d.count - 1) }
                Text(verbatim: "\(d.count)")
                    .font(TTFont.workSans(20, weight: .semibold)).monospacedDigit()
                    .frame(minWidth: 96)
                roundStep("+", label: "More") { draft?.count = min(6, d.count + 1) }
            }
            .padding(.vertical, 6)
            label("SIZE")
            chipRow {
                ForEach(Array(NutSize.piece.enumerated()), id: \.offset) { i, s in
                    chip(Text(s.title), on: d.size == i) { draft?.size = i }
                }
            }
        }
    }

    private func plateOptions(_ d: NutDraft) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            label("PORTION")
            chipRow {
                ForEach(Array(NutSize.plate.enumerated()), id: \.offset) { i, s in
                    chip(Text(s.title), on: d.size == i) { draft?.size = i }
                }
            }
        }
    }

    private func customNutrition(_ d: NutDraft) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            label("CALORIES & MACROS (OPTIONAL)")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                macroInputField(
                    title: "Calories",
                    unit: "kcal",
                    text: Binding(
                        get: { draft?.customKcal ?? "" },
                        set: { draft?.customKcal = $0.filter(\.isNumber) }
                    ),
                    decimal: false
                )
                macroInputField(
                    title: "Protein",
                    unit: "g",
                    text: Binding(
                        get: { draft?.customProtein ?? "" },
                        set: { draft?.customProtein = sanitizeDecimal($0) }
                    ),
                    decimal: true
                )
                macroInputField(
                    title: "Carbs",
                    unit: "g",
                    text: Binding(
                        get: { draft?.customCarbs ?? "" },
                        set: { draft?.customCarbs = sanitizeDecimal($0) }
                    ),
                    decimal: true
                )
                macroInputField(
                    title: "Fat",
                    unit: "g",
                    text: Binding(
                        get: { draft?.customFat ?? "" },
                        set: { draft?.customFat = sanitizeDecimal($0) }
                    ),
                    decimal: true
                )
            }
        }
    }

    private func macroInputField(title: LocalizedStringKey, unit: String, text: Binding<String>, decimal: Bool) -> some View {
        HStack(spacing: 6) {
            TextField(title, text: text)
                .keyboardType(decimal ? .decimalPad : .numberPad)
                .font(TTFont.workSans(15, weight: .semibold))
            Text(verbatim: unit)
                .font(TTFont.workSans(12, weight: .regular))
                .foregroundStyle(NutStyle.mute)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color(red: 228 / 255, green: 228 / 255, blue: 231 / 255), lineWidth: 1.5)
        )
    }

    private func sanitizeDecimal(_ input: String) -> String {
        var seenDot = false
        return String(input.filter { ch in
            if ch.isNumber { return true }
            if ch == "." && !seenDot { seenDot = true; return true }
            return false
        })
    }

    private func chipRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        // Wraps to a second line at large text sizes.
        NutFlow(spacing: 8) { content() }
    }

    private func chip(_ title: Text, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            title
                .font(TTFont.workSans(14, weight: .medium))
                .foregroundStyle(on ? Color.white : TTColor.ink)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(on ? Color.black : Color.white)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(on ? Color.black : Color(red: 228 / 255, green: 228 / 255, blue: 231 / 255), lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func label(_ text: LocalizedStringKey) -> some View {
        Text(text).font(TTFont.workSans(12, weight: .semibold)).tracking(1.4).foregroundStyle(NutStyle.mute)
            .padding(.top, 12).padding(.bottom, 6).padding(.horizontal, 2)
    }

    private func roundStep(_ glyph: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: glyph).font(TTFont.workSans(22, weight: .regular)).foregroundStyle(TTColor.ink)
                .frame(width: 44, height: 44)
                .overlay(Circle().stroke(Color(red: 212 / 255, green: 212 / 255, blue: 216 / 255), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func seg(_ title: LocalizedStringKey, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(TTFont.workSans(15, weight: on ? .semibold : .medium))
                .foregroundStyle(on ? Color(white: 0.07) : Color(red: 85 / 255, green: 85 / 255, blue: 91 / 255))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(on ? Color.white : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: on ? .black.opacity(0.16) : .clear, radius: 1.5, y: 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func estimate(_ m: MacroEstimate) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                if m.calories > 0 {
                    Text("\(m.calories) kcal").font(TTFont.workSans(18, weight: .bold)).monospacedDigit()
                } else {
                    Text(verbatim: "— kcal").font(TTFont.workSans(18, weight: .bold))
                }
                Text("Estimate").font(TTFont.workSans(13, weight: .regular).italic()).foregroundStyle(NutStyle.mute)
            }
            Spacer(minLength: 4)
            macroCell("Protein", m.protein)
            macroCell("Carbs", m.carbs)
            macroCell("Fat", m.fat)
        }
        .foregroundStyle(TTColor.ink)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(NutStyle.field)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.top, 10).padding(.bottom, 2)
        .accessibilityElement(children: .combine)
    }

    private func macroCell(_ title: LocalizedStringKey, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(TTFont.workSans(12, weight: .regular)).foregroundStyle(Color(white: 0.27))
            Text(verbatim: "\(value.formatted(.number.precision(.fractionLength(0...1)))) g")
                .font(TTFont.workSans(15, weight: .bold)).monospacedDigit()
        }
    }

    private func sameMinute(_ a: Date, _ b: Date) -> Bool {
        Calendar.current.isDate(a, equalTo: b, toGranularity: .minute)
    }

    private func setStatus(_ status: String) {
        guard var d = draft else { return }
        d.status = status
        if status == "planned", d.time <= now { d.time = now.addingTimeInterval(78 * 60) }
        if status == "eaten", d.time > now { d.time = now }
        // Never past the end of today (planned entries are for later today only).
        if let end = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: now), d.time > end { d.time = end }
        d.timeTouched = true
        draft = d
    }

    private func shiftTime(_ minutes: Int, ate: Bool, endOfDay: Date) {
        guard var d = draft else { return }
        var t = d.time.addingTimeInterval(Double(minutes) * 60)
        if ate { t = min(now, t) } else { t = min(endOfDay, max(now.addingTimeInterval(15 * 60), t)) }
        d.time = t
        d.timeTouched = true
        draft = d
    }

    // MARK: Save

    private func save() {
        guard let d = draft, !saving else { return }
        saving = true
        errorText = nil
        let macros = d.macros
        Task {
            do {
                var savedName = d.name
                var savedTime = d.time
                if let editing {
                    var body = UpdateMealBody(portionGrams: d.portion, macros: macros, status: d.status, kind: d.kind.rawValue, detail: d.detail)
                    if d.timeTouched || d.status == "planned" { body.eatenAt = d.time }
                    let updated = try await store.updateMeal(editing, changes: body)
                    savedName = updated.name; savedTime = updated.eatenAt
                } else {
                    let trimmedName = d.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalName = trimmedName.isEmpty ? String(localized: "Meal") : trimmedName
                    let trimmedNotes = d.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                    let meal = Meal(
                        id: UUID().uuidString, traineeId: store.currentTrainee?.id ?? "", name: finalName,
                        eatenAt: d.time, portionGrams: d.portion, macros: macros,
                        source: d.isCustom ? "custom" : "log", isEstimate: true,
                        mealType: d.mealType.rawValue,
                        notes: trimmedNotes.isEmpty ? nil : trimmedNotes,
                        status: d.status, kind: d.kind.rawValue, detail: d.detail
                    )
                    // "Eaten now" leaves the time to the server; a chosen or planned time is sent.
                    try await store.saveMeal(meal, photo: activePhoto, sendsEatenAt: d.status == "planned" || d.timeTouched)
                    savedName = finalName
                }
                saving = false
                let time = savedTime.formatted(date: .omitted, time: .shortened)
                let text = d.status == "planned"
                    ? String(format: String(localized: "%@ planned · %@"), savedName, time)
                    : String(format: String(localized: "%@ saved · %@"), savedName, time)
                close {
                    onSaved(TTToastMessage(text: text, style: .success))
                    UIAccessibility.post(notification: .announcement, argument: text)
                }
            } catch {
                // Inputs stay as they are so the person can try again.
                saving = false
                errorText = error.localizedDescription.isEmpty ? String(localized: "Couldn’t save entry") : error.localizedDescription
            }
        }
    }
}

// MARK: - Compatibility: other screens open the add sheet as a normal sheet (centre "+" menu)

struct ManualMealView: View {
    @Environment(\.dismiss) private var dismiss
    let day: Date
    var prefillName: String? = nil
    var initialPhoto: UIImage? = nil
    var onSaved: ((TTToastMessage) -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color(red: 212 / 255, green: 212 / 255, blue: 216 / 255))
                .frame(width: 40, height: 5).padding(.top, 8).padding(.bottom, 10)
            ScrollView {
                NutritionEntryContent(
                    editing: nil,
                    initialPhoto: initialPhoto,
                    initialQuery: prefillName,
                    close: { after in dismiss(); after?() },
                    onSaved: { toast in onSaved?(toast) },
                    onDelete: { _ in }
                )
                    .padding(.horizontal, 18)
                    .padding(.bottom, 24)
            }
        }
        .background(Color.white.ignoresSafeArea())
    }
}

/// Home and the + menu: the Add food sheet (capture buttons, Search, Frequent, Recent) in a normal sheet.
/// "Take photo / Scan" and "Photo library" close it first; the caller starts the capture after the dismissal.
struct TTAddFoodSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var onSaved: (TTToastMessage) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color(red: 212 / 255, green: 212 / 255, blue: 216 / 255))
                .frame(width: 40, height: 5).padding(.top, 8).padding(.bottom, 10)
                .accessibilityHidden(true)
            ScrollView {
                NutritionEntryContent(
                    editing: nil,
                    close: { after in dismiss(); after?() },
                    onSaved: { toast in
                        NotificationCenter.default.post(name: .ttMealSaved, object: nil)
                        onSaved(toast)
                    },
                    onDelete: { _ in }
                )
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color.white.ignoresSafeArea())
        .task { await store.loadActiveTraineeMealPlan() }   // for the "Coach's …" shortcut
    }
}

// MARK: - My Foods (the trainee's own foods + frequent meals), embedded in the Add food sheet

/// Custom foods first, then frequent meals the trainee has not removed. "+" logs one right now; the row opens the editable details.
struct NutSavedFoodsContent: View {
    @Environment(AppStore.self) private var store
    let close: (_ after: (() -> Void)?) -> Void
    let onSaved: (TTToastMessage) -> Void
    let onEdit: (SavedCustomFood) -> Void
    let onPickCustom: (SavedCustomFood) -> Void
    let onPickFrequent: (FrequentMeal) -> Void

    @State private var busyKey: String?
    @State private var errorText: String?
    @State private var removedNote: (text: String, undo: () -> Void)?

    private enum Entry: Identifiable {
        case custom(SavedCustomFood)
        case frequent(FrequentMeal)
        var id: String {
            switch self {
            case .custom(let f): "c-\(f.id)"
            case .frequent(let m): "f-\(m.id)"
            }
        }
    }

    private var entries: [Entry] {
        store.savedCustomFoods.map(Entry.custom) + store.visibleFrequentMeals.map(Entry.frequent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let removedNote {
                HStack(spacing: 8) {
                    Text(verbatim: removedNote.text)
                        .font(TTFont.workSans(13, weight: .medium)).foregroundStyle(TTColor.ink)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("Undo") {
                        removedNote.undo()
                        self.removedNote = nil
                    }
                    .font(TTFont.workSans(14, weight: .semibold))
                    .foregroundStyle(NutStyle.accentText)
                    .frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal, 12)
                .background(NutStyle.field)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.vertical, 6)
            }

            if let errorText {
                Text(verbatim: errorText).font(TTFont.body(13)).foregroundStyle(NutStyle.danger).padding(.vertical, 6)
            }

            if entries.isEmpty {
                Text("No saved foods yet — create your go-to meals for 1-tap logging.")
                    .font(TTFont.body(14)).foregroundStyle(NutStyle.mute)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24).padding(.horizontal, 12)
            } else {
                ForEach(Array(entries.enumerated()), id: \.element.id) { i, entry in
                    row(entry, first: i == 0)
                }
            }
        }
    }

    private func macroLine(kcal: Int, p: Double, c: Double, f: Double) -> String {
        func g(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1))) }
        var parts: [String] = []
        if kcal > 0 { parts.append("\(kcal) kcal") }
        if p > 0 { parts.append("P \(g(p))g") }
        if c > 0 { parts.append("C \(g(c))g") }
        if f > 0 { parts.append("F \(g(f))g") }
        return parts.isEmpty ? String(localized: "No nutrition added") : parts.joined(separator: " · ")
    }

    private func row(_ entry: Entry, first: Bool) -> some View {
        let name: String, subtitle: String, macros: String, kind: String?
        switch entry {
        case .custom(let food):
            name = food.name; subtitle = food.portionLabel; kind = food.kind
            macros = macroLine(kcal: food.calories, p: food.protein, c: food.carbs, f: food.fat)
        case .frequent(let m):
            name = m.name
            subtitle = (m.detail ?? "").isEmpty ? String(format: String(localized: "Logged %lld×"), m.count ?? 0) : (m.detail ?? "")
            kind = m.kind
            macros = macroLine(kcal: Int((m.calories ?? 0).rounded()), p: m.proteinG ?? 0, c: m.carbsG ?? 0, f: m.fatG ?? 0)
        }
        let busy = busyKey == entry.id
        return HStack(spacing: 4) {
            Button {
                switch entry {
                case .custom(let food): onPickCustom(food)
                case .frequent(let m): onPickFrequent(m)
                }
            } label: {
                HStack(spacing: 10) {
                    NutTile(name: name, kind: kind, planned: false, hasPhoto: false)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: name).font(TTFont.workSans(15, weight: .semibold)).foregroundStyle(TTColor.ink).lineLimit(1)
                        if !subtitle.isEmpty {
                            Text(verbatim: subtitle).font(TTFont.workSans(12, weight: .regular)).foregroundStyle(NutStyle.mute).lineLimit(1)
                        }
                        Text(verbatim: macros).font(TTFont.workSans(12, weight: .medium)).monospacedDigit().foregroundStyle(NutStyle.mute).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 60)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button { log(entry) } label: {
                ZStack {
                    if busy { ProgressView().tint(NutStyle.orange) } else {
                        Image(systemName: "plus").font(.system(size: 16, weight: .bold)).foregroundStyle(NutStyle.orange)
                    }
                }
                .frame(width: 34, height: 34)
                .background(NutStyle.orange.opacity(0.12))
                .clipShape(Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busyKey != nil)
            .accessibilityLabel(Text(String(format: String(localized: "Quick log %@"), name)))

            Menu {
                if case .custom(let food) = entry {
                    Button { onEdit(food) } label: { Label("Edit", systemImage: "pencil") }
                }
                Button(role: .destructive) { remove(entry) } label: { Label("Remove", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(NutStyle.mute)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(String(format: String(localized: "More options for %@"), name)))
        }
        .overlay(alignment: .top) { if !first { Rectangle().fill(NutStyle.line).frame(height: 1) } }
    }

    private func log(_ entry: Entry) {
        guard busyKey == nil else { return }
        busyKey = entry.id
        errorText = nil
        let store = self.store
        Task {
            do {
                let saved: Meal
                switch entry {
                case .custom(let food): saved = try await store.logSavedCustomFood(food)
                case .frequent(let m): saved = try await store.logFrequentMealAgain(m)
                }
                busyKey = nil
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                NotificationCenter.default.post(name: .ttMealSaved, object: nil)
                let toast = store.addedToast(for: saved)
                close {
                    onSaved(toast)
                    UIAccessibility.post(notification: .announcement, argument: toast.text)
                }
            } catch {
                busyKey = nil
                errorText = error.localizedDescription.isEmpty ? String(localized: "Couldn’t save entry") : error.localizedDescription
            }
        }
    }

    private func remove(_ entry: Entry) {
        switch entry {
        case .custom(let food):
            store.deleteSavedCustomFood(id: food.id)
            removedNote = (String(format: String(localized: "Removed %@"), food.name), { store.addSavedCustomFood(food) })
        case .frequent(let m):
            store.hideFrequentMeal(name: m.name)
            removedNote = (String(format: String(localized: "Removed %@"), m.name), { store.unhideFrequentMeal(name: m.name) })
        }
    }
}

// MARK: - Create / edit custom food

struct NutCustomFoodContent: View {
    @Environment(AppStore.self) private var store
    let editing: SavedCustomFood?
    let close: (_ after: (() -> Void)?) -> Void
    let onSaved: (TTToastMessage) -> Void
    /// Inline use (inside the Add food sheet): Cancel returns to the list instead of closing the sheet.
    var onCancel: (() -> Void)? = nil
    /// Inline use: after saving a food without logging it, return to the list (no toast host is visible).
    var onDone: (() -> Void)? = nil

    @State private var name: String
    @State private var kind: String
    @State private var portion: String
    @State private var kcal: String
    @State private var protein: String
    @State private var carbs: String
    @State private var fat: String
    @State private var logToday = true
    @State private var saving = false
    @State private var errorText: String?

    init(
        editing: SavedCustomFood?, prefillName: String = "",
        close: @escaping (_ after: (() -> Void)?) -> Void, onSaved: @escaping (TTToastMessage) -> Void,
        onCancel: (() -> Void)? = nil, onDone: (() -> Void)? = nil
    ) {
        self.editing = editing
        self.close = close
        self.onSaved = onSaved
        self.onCancel = onCancel
        self.onDone = onDone
        func g(_ v: Double) -> String { v > 0 ? v.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) : "" }
        _name = State(initialValue: editing?.name ?? prefillName)
        _kind = State(initialValue: editing?.kind ?? "plate")
        _portion = State(initialValue: editing?.portionLabel ?? "")
        _kcal = State(initialValue: (editing?.calories ?? 0) > 0 ? String(editing?.calories ?? 0) : "")
        _protein = State(initialValue: g(editing?.protein ?? 0))
        _carbs = State(initialValue: g(editing?.carbs ?? 0))
        _fat = State(initialValue: g(editing?.fat ?? 0))
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if let onCancel { TTSheetBackButton(action: onCancel) }
                Text(editing == nil ? "Add custom food" : "Edit custom food")
                    .font(TTFont.workSans(20, weight: .bold)).foregroundStyle(TTColor.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.leading, onCancel == nil ? 0 : -8)
            .padding(.bottom, 10)

            field("Food name", text: $name, placeholder: "e.g. Chicken bowl, Apple", keyboard: .default)

            fieldLabel("Category")
            HStack(spacing: 0) {
                kindButton("Plate", "plate")
                kindButton("Piece", "piece")
                kindButton("Drink", "drink")
            }
            .padding(3)
            .background(NutStyle.track)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

            field("Portion", text: $portion, placeholder: "e.g. 1 bowl, 250 ml", keyboard: .default)
            field("Calories", text: $kcal, placeholder: "0", keyboard: .numberPad)
                .onChange(of: kcal) { _, v in kcal = v.filter(\.isNumber) }
            HStack(spacing: 10) {
                field("Protein (g)", text: $protein, placeholder: "0", keyboard: .decimalPad)
                field("Carbs (g)", text: $carbs, placeholder: "0", keyboard: .decimalPad)
                field("Fat (g)", text: $fat, placeholder: "0", keyboard: .decimalPad)
            }
            .onChange(of: protein) { _, v in protein = Self.decimal(v) }
            .onChange(of: carbs) { _, v in carbs = Self.decimal(v) }
            .onChange(of: fat) { _, v in fat = Self.decimal(v) }

            if editing == nil {
                Toggle(isOn: $logToday) {
                    Text("Log for today too").font(TTFont.workSans(15, weight: .medium)).foregroundStyle(TTColor.ink)
                }
                .tint(NutStyle.orange)
                .frame(minHeight: 44)
                .padding(.top, 8)
            }

            if let errorText {
                Text(verbatim: errorText).font(TTFont.body(13)).foregroundStyle(NutStyle.danger).padding(.top, 4)
            }

            nutPanelButton(saving ? "Saving…" : (editing == nil ? "Save food" : "Save changes"), style: .primary, loading: saving) { save() }
                .disabled(saving || trimmedName.isEmpty)
                .opacity(trimmedName.isEmpty ? 0.4 : 1)
                .padding(.top, 10)
            nutPanelButton("Cancel", style: .ghost) { if let onCancel { onCancel() } else { close(nil) } }
                .disabled(saving)
                .padding(.bottom, 12)
        }
    }

    private static func decimal(_ raw: String) -> String {
        var seen = false
        return String(raw.replacingOccurrences(of: ",", with: ".").filter { ch in
            if ch.isNumber { return true }
            if ch == ".", !seen { seen = true; return true }
            return false
        })
    }

    private func fieldLabel(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(TTFont.workSans(12, weight: .semibold)).tracking(1.0)
            .foregroundStyle(NutStyle.mute)
            .padding(.top, 12).padding(.bottom, 6)
    }

    private func field(_ title: LocalizedStringKey, text: Binding<String>, placeholder: LocalizedStringKey, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            fieldLabel(title)
            TextField(placeholder, text: text)
                .font(TTFont.body(15))
                .keyboardType(keyboard)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(NutStyle.field)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel(Text(title))
        }
    }

    private func kindButton(_ title: LocalizedStringKey, _ value: String) -> some View {
        Button { kind = value } label: {
            Text(title)
                .font(TTFont.workSans(15, weight: kind == value ? .semibold : .medium))
                .foregroundStyle(kind == value ? Color(white: 0.07) : Color(red: 85 / 255, green: 85 / 255, blue: 91 / 255))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(kind == value ? Color.white : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(kind == value ? .isSelected : [])
    }

    /// "250 ml" / "180 g" in the portion text, else a plain default for the category (the macros are what the person typed).
    private var gramsValue: Double {
        let pattern = #"(\d+(?:[.,]\d+)?)\s*(?:g|ml)\b"#
        if let r = portion.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
            let digits = portion[r].prefix { $0.isNumber || $0 == "." || $0 == "," }.replacingOccurrences(of: ",", with: ".")
            if let v = Double(digits), v > 0 { return v }
        }
        switch kind {
        case "piece": return NutDraft.pieceBase
        case "drink": return 250
        default: return NutDraft.plateBase
        }
    }

    private func save() {
        guard !saving, !trimmedName.isEmpty else { return }
        saving = true
        errorText = nil
        let food = SavedCustomFood(
            id: editing?.id ?? UUID().uuidString,
            name: trimmedName,
            portionLabel: portion.trimmingCharacters(in: .whitespacesAndNewlines),
            calories: Int(kcal) ?? 0,
            protein: Double(protein) ?? 0,
            carbs: Double(carbs) ?? 0,
            fat: Double(fat) ?? 0,
            kind: kind,
            grams: gramsValue
        )
        let store = self.store
        if editing != nil {
            store.updateSavedCustomFood(food)
            saving = false
            if let onDone { onDone(); return }
            close { onSaved(TTToastMessage(text: String(localized: "Changes saved"), style: .success)) }
            return
        }
        store.addSavedCustomFood(food)
        guard logToday else {
            saving = false
            if let onDone { onDone(); return }
            close { onSaved(TTToastMessage(text: String(format: String(localized: "Saved %@"), food.name), style: .success)) }
            return
        }
        Task {
            do {
                let saved = try await store.logSavedCustomFood(food)
                saving = false
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                NotificationCenter.default.post(name: .ttMealSaved, object: nil)
                let toast = store.addedToast(for: saved)
                close { onSaved(toast) }
            } catch {
                // The food itself is saved; only logging it for today failed.
                saving = false
                errorText = error.localizedDescription.isEmpty ? String(localized: "Couldn’t save entry") : error.localizedDescription
            }
        }
    }
}
