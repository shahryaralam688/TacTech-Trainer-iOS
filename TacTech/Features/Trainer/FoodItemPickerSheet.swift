import SwiftUI

/// One food / supplement line while a plan is being built (not yet saved).
struct MealPlanItemDraft: Identifiable, Hashable {
    var id = UUID()
    var foodReferenceId: String?
    var kind: MealItemKind = .food
    var name = ""
    var quantity: Double = 100
    var unit = "g"
    var kcal = 0
    var protein = 0.0
    var carbs = 0.0
    var fat = 0.0
    var timingNote = ""
    var swapNote = ""

    var macroLine: String {
        "\(quantity.formatted(.number.precision(.fractionLength(0...1)))) \(unit) · \(kcal) kcal · P \(Int(protein.rounded()))g · C \(Int(carbs.rounded()))g · F \(Int(fat.rounded()))g"
    }
}

extension MealItemKind: Hashable {}

/// Pick a food / supplement (search or custom), then set quantity, unit and notes.
struct FoodItemPickerSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let initialKind: MealItemKind
    /// Editing an existing line: opens straight on the details.
    let editing: MealPlanItemDraft?
    let onSave: (MealPlanItemDraft) -> Void

    private enum Filter: String, CaseIterable, Identifiable {
        case all, foods, supplements
        var id: String { rawValue }
        var title: LocalizedStringKey { self == .all ? "All" : (self == .foods ? "Foods" : "Supplements") }
    }

    private static let units = ["g", "ml", "scoop", "piece", "capsule", "tablet", "tbsp", "cup"]

    @State private var filter: Filter = .all
    @State private var query = ""
    @State private var results: [FoodSearchResult] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var draft: MealPlanItemDraft?
    /// Set when the draft came from the catalog (per-100 g values scale with g / ml).
    @State private var source: FoodSearchResult?
    @State private var quantityText = "100"
    @State private var kcalText = ""
    @State private var proteinText = ""
    @State private var carbsText = ""
    @State private var fatText = ""

    private var autoScales: Bool { source != nil && ["g", "ml"].contains(draft?.unit ?? "") }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if draft == nil { browse } else { configure }
        }
        .background(Color.white.ignoresSafeArea())
        .onAppear {
            filter = initialKind == .supplement ? .supplements : .foods
            if let editing {
                draft = editing
                quantityText = Self.text(editing.quantity)
                syncMacroTexts(from: editing)
            } else {
                runSearch()
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 4) {
            if draft != nil, editing == nil {
                TTSheetBackButton { draft = nil; source = nil }
            }
            Text(draft == nil ? "Add item" : (editing == nil ? "Item details" : "Edit item"))
                .font(TTFont.workSans(20, weight: .bold)).foregroundStyle(TTColor.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            TTSheetCloseButton { dismiss() }
        }
        .padding(.horizontal, 14).padding(.top, 14)
    }

    // MARK: Browse (search + filter + custom)

    private var browse: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                ForEach(Filter.allCases) { f in
                    Button { filter = f; runSearch() } label: {
                        Text(f.title)
                            .font(TTFont.workSans(14, weight: filter == f ? .semibold : .medium))
                            .foregroundStyle(filter == f ? Color.black : Color(white: 0.4))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(filter == f ? Color.white : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(filter == f ? .isSelected : [])
                }
            }
            .padding(3).background(Color(white: 0.93)).clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .padding(.horizontal, 18)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color(white: 0.45)).accessibilityHidden(true)
                TextField("Search foods…", text: $query)
                    .font(TTFont.body(16))
                    .onChange(of: query) { _, _ in runSearch(debounce: true) }
            }
            .padding(.horizontal, 14).frame(height: 46)
            .background(TTColor.subtleCard).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 18)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Button { startCustom() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus").font(.system(size: 14, weight: .bold))
                            Text("Custom item").font(TTFont.workSans(15, weight: .semibold))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(Color(red: 194 / 255, green: 65 / 255, blue: 12 / 255))
                        .frame(minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                        ForEach(results) { food in
                            Button { choose(food) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: food.name).font(TTFont.workSans(15, weight: .semibold)).foregroundStyle(TTColor.ink)
                                        Text(verbatim: "\(Int(food.kcalPer100g.rounded())) kcal / 100 g · P \(Int(food.proteinPer100g.rounded()))g")
                                            .font(TTFont.workSans(12, weight: .regular)).monospacedDigit().foregroundStyle(TTColor.inkMuted)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "plus.circle.fill").font(.system(size: 22)).foregroundStyle(TTColor.actionOrange.opacity(0.9))
                                        .accessibilityHidden(true)
                                }
                                .frame(minHeight: 56).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                        if results.isEmpty {
                            Text("No match. Try another name or add a custom item.")
                                .font(TTFont.body(14)).foregroundStyle(TTColor.inkMuted).padding(.vertical, 12)
                        }
                }
                .padding(.horizontal, 18).padding(.bottom, 24)
            }
        }
        .padding(.top, 10)
    }

    private func runSearch(debounce: Bool = false) {
        searchTask?.cancel()
        let q = query
        searchTask = Task {
            if debounce { try? await Task.sleep(nanoseconds: 250_000_000) }
            guard !Task.isCancelled else { return }
            let category = filter == .supplements ? "supplement" : (filter == .foods ? "food" : "all")
            let found = await store.searchFoods(query: q, category: category, limit: 30)
            if !Task.isCancelled { results = found }
        }
    }

    // MARK: Configure (quantity, unit, macros, notes)

    private var configure: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if source == nil {
                    field("Name") {
                        TextField("e.g. Biryani, Creatine", text: nameBinding).font(TTFont.body(15))
                    }
                }
                HStack(spacing: 10) {
                    field("Quantity") {
                        TextField("100", text: $quantityText).keyboardType(.decimalPad).font(TTFont.body(15))
                            .onChange(of: quantityText) { _, v in
                                quantityText = Self.decimal(v)
                                draft?.quantity = Double(quantityText) ?? 0
                                rescale()
                            }
                    }
                    field("Unit") {
                        Menu {
                            ForEach(Self.units, id: \.self) { u in Button(u) { draft?.unit = u; rescale() } }
                        } label: {
                            HStack {
                                Text(verbatim: draft?.unit ?? "g").font(TTFont.body(15)).foregroundStyle(TTColor.ink)
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(white: 0.5))
                            }
                            .frame(minHeight: 22)
                        }
                    }
                }

                TTSegmentedPill(
                    items: [MealItemKind.food, MealItemKind.supplement],
                    selection: kindBinding,
                    title: { $0 == .food ? "Food" : "Supplement" }
                )

                if autoScales {
                    Text(verbatim: previewLine)
                        .font(TTFont.workSans(15, weight: .semibold)).monospacedDigit().foregroundStyle(TTColor.ink)
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(TTColor.subtleCard).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    // Custom items, and catalog foods in scoops / pieces / …: the coach types the numbers for this quantity.
                    HStack(spacing: 8) {
                        macroField("kcal", text: $kcalText) { draft?.kcal = Int($0) ?? 0 }
                        macroField("P g", text: $proteinText) { draft?.protein = Double($0) ?? 0 }
                        macroField("C g", text: $carbsText) { draft?.carbs = Double($0) ?? 0 }
                        macroField("F g", text: $fatText) { draft?.fat = Double($0) ?? 0 }
                    }
                }

                field("Timing note") {
                    TextField("e.g. Mix with 300ml water post-workout", text: noteBinding(\.timingNote)).font(TTFont.body(15))
                }
                field("Swap note") {
                    TextField("e.g. Or 150g Boiled Chana", text: noteBinding(\.swapNote)).font(TTFont.body(15))
                }

                Button { save() } label: {
                    Text(editing == nil ? "Add to slot" : "Save item")
                        .font(TTFont.workSans(16, weight: .semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(TTColor.actionOrange).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!canSave)
                .opacity(canSave ? 1 : 0.4)
                .padding(.top, 6)
            }
            .padding(18)
        }
    }

    private var canSave: Bool {
        guard let d = draft else { return false }
        return !d.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && d.quantity > 0
    }

    private var previewLine: String {
        guard let d = draft else { return "" }
        return "\(d.kcal) kcal · P \(Int(d.protein.rounded()))g · C \(Int(d.carbs.rounded()))g · F \(Int(d.fat.rounded()))g"
    }

    private var nameBinding: Binding<String> {
        Binding(get: { draft?.name ?? "" }, set: { draft?.name = $0 })
    }

    private var kindBinding: Binding<MealItemKind> {
        Binding(get: { draft?.kind ?? .food }, set: { draft?.kind = $0 })
    }

    private func noteBinding(_ keyPath: WritableKeyPath<MealPlanItemDraft, String>) -> Binding<String> {
        Binding(get: { draft?[keyPath: keyPath] ?? "" }, set: { draft?[keyPath: keyPath] = $0 })
    }

    private func field<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(TTFont.workSans(12, weight: .semibold)).tracking(0.8).foregroundStyle(TTColor.inkMuted)
            content()
                .padding(.horizontal, 14).frame(minHeight: 46)
                .background(TTColor.subtleCard).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func macroField(_ title: String, text: Binding<String>, onChange: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(TTFont.workSans(11, weight: .semibold)).foregroundStyle(TTColor.inkMuted)
            TextField("0", text: text)
                .keyboardType(.decimalPad).font(TTFont.body(15))
                .padding(.horizontal, 10).frame(minHeight: 44)
                .background(TTColor.subtleCard).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onChange(of: text.wrappedValue) { _, v in
                    let cleaned = Self.decimal(v)
                    if cleaned != v { text.wrappedValue = cleaned }
                    onChange(cleaned)
                }
        }
    }

    // MARK: Actions

    private func choose(_ food: FoodSearchResult) {
        source = food
        var d = MealPlanItemDraft()
        d.kind = food.isSupplement ? .supplement : .food
        d.name = food.name
        d.foodReferenceId = food.id.hasPrefix("local-") ? nil : food.id
        d.quantity = food.defaultServingG > 0 ? food.defaultServingG : 100
        d.unit = "g"
        draft = d
        quantityText = Self.text(d.quantity)
        rescale()
    }

    private func startCustom() {
        source = nil
        var d = MealPlanItemDraft()
        d.kind = (filter == .supplements || initialKind == .supplement) ? .supplement : .food
        d.quantity = 1
        d.unit = d.kind == .supplement ? "scoop" : "piece"
        draft = d
        quantityText = "1"
        syncMacroTexts(from: d)
    }

    /// Catalog food in g / ml: macros follow the quantity. Other units keep what the coach typed.
    private func rescale() {
        guard var d = draft else { return }
        if let source, ["g", "ml"].contains(d.unit) {
            let k = d.quantity / 100
            d.kcal = Int((source.kcalPer100g * k).rounded())
            d.protein = source.proteinPer100g * k
            d.carbs = source.carbsPer100g * k
            d.fat = source.fatPer100g * k
            draft = d
        }
        syncMacroTexts(from: draft ?? d)
    }

    private func syncMacroTexts(from d: MealPlanItemDraft) {
        kcalText = d.kcal > 0 ? String(d.kcal) : ""
        proteinText = d.protein > 0 ? Self.text(d.protein) : ""
        carbsText = d.carbs > 0 ? Self.text(d.carbs) : ""
        fatText = d.fat > 0 ? Self.text(d.fat) : ""
    }

    private func save() {
        guard var d = draft, canSave else { return }
        d.name = d.name.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(d)
        dismiss()
    }

    private static func text(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }

    private static func decimal(_ raw: String) -> String {
        var seen = false
        return String(raw.replacingOccurrences(of: ",", with: ".").filter { ch in
            if ch.isNumber { return true }
            if ch == ".", !seen { seen = true; return true }
            return false
        })
    }
}
