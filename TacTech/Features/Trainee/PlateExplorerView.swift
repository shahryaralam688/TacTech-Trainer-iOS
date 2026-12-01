import SwiftUI
import PhotosUI
import Vision
import CoreImage

/// Standalone food-photo explorer: take or pick a meal photo, let the AI find the foods, tap any food to lift it off the
/// plate, adjust it (variant, modifier, portion) and optionally log only the foods you keep.
struct PlateExplorerView: View {
    /// Called after a successful log, once this screen is gone (the caller shows the "meal logged" popup).
    var onLogged: ((Meal) -> Void)?

    init(onLogged: ((Meal) -> Void)? = nil) {
        self.onLogged = onLogged
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Phase: Equatable {
        case pick
        case analyzing
        case explore
        case failed(String)
    }

    /// What the person changed on one food. Everything is computed locally from the analysis.
    private struct Draft {
        var included = true
        /// 0 = the detected food, 1… = `foodAlternatives`.
        var variant = 0
        var modifier: Int
        /// Grams (or ml) of the whole portion.
        var amount: Double
    }

    /// One detected food. `id` is its position in the answer, so cached crops stay valid for the whole session.
    private struct PlateFood: Identifiable {
        let id: Int
        let item: AnalyzedMealItem
        let kind: NutKind
        let profile: NutModifierProfile?
        let initialModifier: Int
        let baseGrams: Double
        /// Weight of one piece (pieces only), from a leading count in the portion label ("2 eggs"), else the whole portion.
        let unitGrams: Double
        let alternatives: [AnalyzedFoodAlternative]

        init(id: Int, item: AnalyzedMealItem) {
            self.id = id
            self.item = item
            let tray = NutTrayBuilder.item(from: item)
            kind = tray.category
            profile = tray.profile
            initialModifier = tray.initialModifier
            baseGrams = max(item.grams ?? 0, 1)
            var count = 1
            if let label = item.portionLabel,
               let m = label.range(of: "^\\s*(\\d{1,2})\\b", options: .regularExpression),
               let n = Int(label[m].trimmingCharacters(in: .whitespaces)), n > 0 {
                count = n
            }
            unitGrams = max(baseGrams / Double(count), 1)
            alternatives = Array((item.foodAlternatives ?? []).prefix(3))
        }

        var name: String {
            let trimmed = (item.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? String(localized: "Food") : trimmed
        }
        var isDrink: Bool { kind == .drink }

        /// Normalized 0…1 rect (origin top-left) from `[ymin, xmin, ymax, xmax]` in 0…1000. nil when absent or invalid.
        var box: CGRect? {
            guard let b = item.box2d, b.count == 4 else { return nil }
            func unit(_ v: Int) -> CGFloat { CGFloat(min(max(v, 0), 1000)) / 1000 }
            let ymin = unit(b[0]), xmin = unit(b[1]), ymax = unit(b[2]), xmax = unit(b[3])
            guard ymax > ymin, xmax > xmin else { return nil }
            return CGRect(x: xmin, y: ymin, width: xmax - xmin, height: ymax - ymin)
        }

        var variantNames: [String] { [name] + alternatives.map(\.name) }

        func makeDraft() -> Draft { Draft(modifier: initialModifier, amount: baseGrams) }

        func displayName(_ d: Draft) -> String {
            d.variant > 0 && alternatives.indices.contains(d.variant - 1) ? alternatives[d.variant - 1].name : name
        }

        func trust(_ d: Draft) -> NutTrust {
            if d.variant > 0, alternatives.indices.contains(d.variant - 1) {
                return NutTrust(raw: alternatives[d.variant - 1].trust)
            }
            return NutTrust(raw: item.trustSource)
        }

        func nutrition(_ d: Draft) -> NutNutrition {
            var n: NutNutrition
            if d.variant > 0, alternatives.indices.contains(d.variant - 1) {
                let a = alternatives[d.variant - 1]
                let k = d.amount / 100
                n = NutNutrition(kcal: a.kcalPer100g * k, p: a.proteinPer100g * k, c: a.carbsPer100g * k, f: a.fatPer100g * k, fiber: 0)
            } else {
                let base = NutNutrition(
                    kcal: item.calories ?? 0, p: item.proteinG ?? 0, c: item.carbsG ?? 0, f: item.fatG ?? 0, fiber: item.fiberG ?? 0
                )
                n = base.scaled(d.amount / baseGrams)
            }
            if let profile { n = profile.adjust(n, selected: d.modifier, initial: initialModifier) }
            return n
        }

        func kcal(_ d: Draft) -> Int { Int(nutrition(d).kcal.rounded()) }

        // Portion dialer bounds & step: 5 g for plates, 10 ml for drinks, 1 piece for pieces.
        var sliderStep: Double {
            switch kind {
            case .drink: 10
            case .piece: max(1, unitGrams)
            case .plate: 5
            }
        }
        var sliderMin: Double {
            switch kind {
            case .piece: max(1, unitGrams)
            case .drink, .plate: min(25, baseGrams)
            }
        }
        var sliderMax: Double {
            let rawMax: Double = switch kind {
            case .piece: max(unitGrams * 24, baseGrams * 4)
            case .drink, .plate: max(2000, baseGrams * 4)
            }
            let step = sliderStep
            let steps = ((rawMax - sliderMin) / step).rounded(.up)
            return sliderMin + max(1, steps) * step
        }

        /// "150 g", "250 ml" or "2 pc".
        func amountText(_ amount: Double) -> String {
            switch kind {
            case .drink: return "\(Int(amount.rounded())) ml"
            case .piece:
                return String(format: String(localized: "%lld pc"), Int((amount / unitGrams).rounded()))
            case .plate: return "\(Int(amount.rounded())) g"
            }
        }

        /// The text saved with the item ("150 g", "250 ml", "2 pc").
        func portionLabel(_ d: Draft) -> String { amountText(d.amount) }
    }

    @State private var phase: Phase = .pick
    @State private var photo: UIImage?
    @State private var foods: [PlateFood] = []
    @State private var drafts: [Int: Draft] = [:]
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var cameraImage: UIImage?
    @State private var analysisTask: Task<Void, Never>?
    @State private var dotsShown = false
    @State private var dotPulse = false
    @State private var shimmer = false
    @State private var isScrubbingPortion = false

    // Focus ("lift") state.
    @State private var focusID: Int?
    @State private var lifted = false
    @State private var swipeDirection = 1
    @State private var tiles: [Int: UIImage] = [:]
    @State private var cutouts: [Int: UIImage] = [:]
    @State private var cutoutTried: Set<Int> = []

    // Logging.
    @State private var logging = false
    @State private var logError: String?

    private let topInset: CGFloat = 60
    private let hintHeight: CGFloat = 26
    private let bottomInset: CGFloat = 172

    private var liftAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.78)
    }

    private let included = Color(red: 52 / 255, green: 199 / 255, blue: 89 / 255)

    // MARK: Body

    var body: some View {
        ZStack {
            TTColor.charcoal.ignoresSafeArea()
            switch phase {
            case .pick: pickBody
            case .analyzing: analyzingBody
            case .explore: exploreBody
            case .failed(let message): failedBody(message)
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: focusID)
        .sensoryFeedback(.success, trigger: dotsShown) { _, new in new }
        .fullScreenCover(isPresented: $showCamera) {
            CameraImagePicker(image: $cameraImage).ignoresSafeArea()
        }
        .onChange(of: cameraImage) { _, new in
            guard let new else { return }
            cameraImage = nil
            start(with: new)
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    start(with: image)
                }
                pickerItem = nil
            }
        }
        .onDisappear { analysisTask?.cancel() }
    }

    // MARK: Picker state

    private var pickBody: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                TTSheetCloseButton { dismiss() }
            }
            .padding(.horizontal, 16)
            Spacer()
            VStack(spacing: 14) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 76, height: 76)
                    .background(Color.white.opacity(0.1), in: Circle())
                    .accessibilityHidden(true)
                Text("Plate Explorer")
                    .font(TTFont.workSans(28, weight: .semibold))
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                Text("Snap or pick a meal photo, then tap any food to inspect or log")
                    .font(TTFont.workSans(15, weight: .regular))
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            Spacer()
            VStack(spacing: 12) {
                Button { showCamera = true } label: {
                    Label("Take Photo", systemImage: "camera.fill")
                        .font(TTFont.workSans(16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(TTColor.actionOrange, in: RoundedRectangle(cornerRadius: TTRadius.md, style: .continuous))
                }
                .buttonStyle(.plain)
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("Choose from Gallery", systemImage: "photo.on.rectangle")
                        .font(TTFont.workSans(16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: TTRadius.md, style: .continuous))
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
    }

    // MARK: Analyzing / failed

    private var analyzingBody: some View {
        ZStack {
            photoBackdrop
            VStack {
                Spacer()
                HStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text("Identifying foods...")
                        .font(TTFont.workSans(15, weight: .medium))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.ultraThinMaterial, in: Capsule())
                .environment(\.colorScheme, .dark)
                .overlay { shimmerSweep }
                .clipShape(Capsule())
                .padding(.bottom, 56)
                .accessibilityElement(children: .combine)
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { shimmer = true }
        }
        .onDisappear { shimmer = false }
    }

    /// A soft highlight sweeping across the pill (off with Reduce Motion).
    private var shimmerSweep: some View {
        GeometryReader { geo in
            LinearGradient(
                colors: [.clear, Color.white.opacity(0.28), .clear],
                startPoint: .leading, endPoint: .trailing
            )
            .frame(width: geo.size.width * 0.5)
            .offset(x: shimmer ? geo.size.width : -geo.size.width * 0.5)
        }
        .allowsHitTesting(false)
        .opacity(reduceMotion ? 0 : 1)
    }

    private func failedBody(_ message: String) -> some View {
        ZStack {
            photoBackdrop
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    TTSheetCloseButton { dismiss() }
                }
                .padding(.horizontal, 16)
                Spacer()
                VStack(spacing: 14) {
                    Text(message)
                        .font(TTFont.workSans(16, weight: .medium))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    if let photo {
                        Button { start(with: photo) } label: {
                            Text("Try again")
                                .font(TTFont.workSans(16, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(TTColor.actionOrange, in: RoundedRectangle(cornerRadius: TTRadius.md, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    Button { resetToPick() } label: {
                        Text("Pick another photo")
                            .font(TTFont.workSans(16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: TTRadius.md, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 32)
            }
        }
    }

    private var photoBackdrop: some View {
        Group {
            if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.vertical, 40)
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: Interactive canvas

    @ViewBuilder
    private var exploreBody: some View {
        if let photo {
            GeometryReader { geo in
                let photoTop = topInset + hintHeight + 4
                let area = CGRect(
                    x: 12,
                    y: photoTop,
                    width: max(1, geo.size.width - 24),
                    height: max(1, geo.size.height - photoTop - bottomInset - 14)
                )
                let imgRect = Self.displayedImageRect(imageSize: photo.size, in: area)
                let focused = focusID != nil
                ZStack(alignment: .topLeading) {
                    ZStack(alignment: .topLeading) {
                        Image(uiImage: photo)
                            .resizable()
                            .frame(width: imgRect.width, height: imgRect.height)
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
                            )
                            .position(x: imgRect.midX, y: imgRect.midY)
                            .accessibilityHidden(true)
                        ForEach(Array(hotspotFoods.enumerated()), id: \.element.id) { order, food in
                            hotspot(food, order: order, imgRect: imgRect)
                        }
                    }
                    .blur(radius: lifted ? 8 : 0)
                    .allowsHitTesting(!focused)
                    .accessibilityHidden(focused)

                    // Canvas chrome fades away while a food is lifted, so only the lifted food, pager, card and × remain.
                    topBar(width: geo.size.width)
                        .opacity(lifted ? 0 : 1)
                        .allowsHitTesting(!focused)
                        .animation(.easeInOut(duration: 0.2), value: lifted)
                        .accessibilityHidden(focused)

                    orientationHint(width: geo.size.width)
                        .opacity(lifted ? 0 : 1)
                        .allowsHitTesting(false)
                        .animation(.easeInOut(duration: 0.2), value: lifted)
                        .accessibilityHidden(focused)

                    bottomBar(size: geo.size)
                        .opacity(lifted ? 0 : 1)
                        .allowsHitTesting(!focused)
                        .animation(.easeInOut(duration: 0.2), value: lifted)
                        .accessibilityHidden(focused)

                    if let id = focusID, foods.contains(where: { $0.id == id }) {
                        focusLayer(id: id, size: geo.size, imgRect: imgRect)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
            .onChange(of: dotsShown) { _, shown in
                if shown && !reduceMotion {
                    withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                        dotPulse = true
                    }
                } else {
                    dotPulse = false
                }
            }
        }
    }

    /// Larger regions first, so a small food on top of a bigger one stays tappable.
    private var hotspotFoods: [PlateFood] {
        foods.filter { $0.box != nil }.sorted {
            ($0.box!.width * $0.box!.height) > ($1.box!.width * $1.box!.height)
        }
    }

    private func isIncluded(_ food: PlateFood) -> Bool { drafts[food.id]?.included ?? true }

    private func draft(_ food: PlateFood) -> Draft { drafts[food.id] ?? food.makeDraft() }

    /// Apple Visual Look Up style frosted orb (24pt) inside a 44×44+ tap target. No text on the photo.
    private func hotspot(_ food: PlateFood, order: Int, imgRect: CGRect) -> some View {
        let r = Self.minimumTapRect(Self.mapped(food.box ?? .zero, into: imgRect))
        let on = isIncluded(food)
        let centerColor = on ? included : Color.white.opacity(0.45)
        let pulseScale: CGFloat = (dotPulse && on && !reduceMotion) ? 1.12 : 1.0
        return Button { select(food) } label: {
            ZStack {
                Color.white.opacity(0.001)
                ZStack {
                    Circle()
                        .fill(.ultraThinMaterial)
                        .overlay(Circle().fill(Color.white.opacity(0.14)))
                        .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1.5))
                        .frame(width: 24, height: 24)
                        .shadow(color: .black.opacity(0.28), radius: 6, y: 2)
                        .environment(\.colorScheme, .dark)

                    Circle()
                        .fill(centerColor)
                        .frame(width: 8, height: 8)
                        .shadow(color: on ? included.opacity(0.85) : .clear, radius: 4)
                        .scaleEffect(pulseScale)
                }
                .scaleEffect(dotsShown || reduceMotion ? 1 : 0.2)
                .opacity(dotsShown ? 1 : 0)
                .animation(
                    reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.6).delay(Double(order) * 0.08),
                    value: dotsShown
                )
                .animation(.easeInOut(duration: 0.2), value: on)
            }
            .frame(width: max(44, r.width), height: max(44, r.height))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .position(x: r.midX, y: r.midY)
        .accessibilityLabel(Text(verbatim: food.name))
        .accessibilityValue(Text(on ? "Included" : "Skipped"))
        .accessibilityHint(Text("Shows nutrition details"))
    }

    private func orientationHint(width: CGFloat) -> some View {
        let count = foods.count
        let text = count == 1
            ? "1 food found · Tap dot to inspect"
            : "\(count) foods found · Tap any dot to inspect"
        return Text(text)
            .font(TTFont.workSans(13, weight: .medium))
            .foregroundStyle(.white.opacity(0.65))
            .lineLimit(1)
            .frame(width: width, height: hintHeight, alignment: .center)
            .offset(y: topInset)
    }

    private func topBar(width: CGFloat) -> some View {
        HStack {
            Button { resetToPick() } label: {
                Label("New photo", systemImage: "camera.viewfinder")
                    .font(TTFont.workSans(14, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Color.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            Spacer()
            TTSheetCloseButton { dismiss() }
        }
        .padding(.horizontal, 16)
        .frame(width: width, height: topInset, alignment: .center)
    }

    private var includedFoods: [PlateFood] { foods.filter(isIncluded) }

    private var includedKcal: Int { includedFoods.reduce(0) { $0 + $1.kcal(draft($1)) } }

    private var includedMacrosSummary: String {
        let totals = includedFoods.reduce((p: 0.0, c: 0.0, f: 0.0)) { acc, food in
            let n = food.nutrition(draft(food))
            return (acc.p + n.p, acc.c + n.c, acc.f + n.f)
        }
        return "P \(Int(totals.p.rounded()))g · C \(Int(totals.c.rounded()))g · F \(Int(totals.f.rounded()))g"
    }

    private func bottomBar(size: CGSize) -> some View {
        VStack(spacing: 12) {
            if let logError {
                Text(logError)
                    .font(TTFont.workSans(13, weight: .medium))
                    .foregroundStyle(Color(red: 1, green: 0.55, blue: 0.5))
                    .lineLimit(2)
                    .padding(.horizontal, 20)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(foods) { food in
                        let d = draft(food)
                        let on = d.included
                        Button { select(food) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(on ? included : .white.opacity(0.38))
                                Text(verbatim: food.displayName(d))
                                    .font(TTFont.workSans(13, weight: .medium))
                                    .foregroundStyle(.white.opacity(on ? 1 : 0.48))
                                    .strikethrough(!on)
                                    .lineLimit(1)
                                Text(verbatim: "\(food.kcal(d).formatted()) kcal")
                                    .font(TTFont.workSans(12, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(on ? 0.6 : 0.35))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(Color.white.opacity(on ? 0.14 : 0.06), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(Text(on ? "Included" : "Skipped"))
                        .accessibilityHint(Text("Shows nutrition details"))
                    }
                }
                .padding(.horizontal, 16)
            }

            if !includedFoods.isEmpty {
                Text(verbatim: includedMacrosSummary)
                    .font(TTFont.workSans(13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }

            Button { logSelected() } label: {
                HStack(spacing: 8) {
                    if logging { ProgressView().tint(.white) }
                    Text(logTitle)
                        .font(TTFont.workSans(16, weight: .semibold))
                        .monospacedDigit()
                }
                .foregroundStyle(.white.opacity(includedFoods.isEmpty ? 0.6 : 1))
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(
                    TTColor.actionOrange.opacity(includedFoods.isEmpty ? 0.35 : 1),
                    in: RoundedRectangle(cornerRadius: TTRadius.md, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(includedFoods.isEmpty || logging)
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 8)
        .frame(width: size.width, height: bottomInset, alignment: .bottom)
        .position(x: size.width / 2, y: size.height - bottomInset / 2)
    }

    private var logTitle: String {
        let n = includedFoods.count
        let kcalText = includedKcal.formatted()
        return n == 1
            ? "Log 1 item · \(kcalText) kcal"
            : "Log \(n) items · \(kcalText) kcal"
    }

    // MARK: Crop & lift

    private struct FocusGeometry {
        var src: CGRect
        var dst: CGRect
        var slotBottom: CGFloat
    }

    private func focusLayer(id: Int, size: CGSize, imgRect: CGRect) -> some View {
        guard let index = foods.firstIndex(where: { $0.id == id }) else { return AnyView(EmptyView()) }
        let food = foods[index]
        let g = focusGeometry(food, size: size, imgRect: imgRect)
        let useFlight = !reduceMotion
        let frame = (lifted || !useFlight) ? g.dst : g.src
        let enter: CGFloat = reduceMotion ? 0 : 70 * CGFloat(swipeDirection)
        let pagerTop = g.slotBottom + 6
        let cardTop = pagerTop + 44 + 4

        return AnyView(
            ZStack(alignment: .topLeading) {
                Color.black.opacity(lifted ? 0.55 : 0)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { closeFocus() }
                    .accessibilityHidden(true)

                ZStack(alignment: .topLeading) {
                    Color.clear
                        .frame(width: size.width, height: cardTop)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 24).onEnded { value in
                                guard !isScrubbingPortion else { return }
                                let dx = value.translation.width, dy = value.translation.height
                                guard abs(dx) > 60, abs(dx) > abs(dy) * 1.4 else { return }
                                move(dx < 0 ? 1 : -1)
                            }
                        )

                    subject(food)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                        .opacity(useFlight ? 1 : (lifted ? 1 : 0))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    pager(index: index)
                        .frame(width: size.width, height: 44)
                        .offset(y: pagerTop)
                        .opacity(lifted ? 1 : 0)

                    ScrollView(showsIndicators: false) {
                        nutritionCard(food)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 24)
                    }
                    .frame(width: size.width, height: max(120, size.height - cardTop))
                    .offset(y: cardTop)
                    .opacity(lifted ? 1 : 0)
                    .offset(y: lifted || reduceMotion ? 0 : 14)
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .id(food.id)
                .transition(
                    .asymmetric(
                        insertion: .offset(x: enter).combined(with: .opacity),
                        removal: .offset(x: -enter).combined(with: .opacity)
                    )
                )

                HStack {
                    Spacer()
                    TTSheetCloseButton { closeFocus() }
                }
                .padding(.horizontal, 16)
                .frame(width: size.width, height: topInset)
                .opacity(lifted ? 1 : 0)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { closeFocus() }
        )
    }

    /// One dot per detected food: the active one is a longer orange capsule. Tap a dot to jump to that food.
    private func pager(index: Int) -> some View {
        HStack(spacing: 0) {
            if foods.count > 1 {
                ForEach(Array(foods.enumerated()), id: \.element.id) { i, food in
                    Button { jump(to: i) } label: {
                        Capsule()
                            .fill(i == index ? TTColor.actionOrange : Color.white.opacity(0.32))
                            .frame(width: i == index ? 18 : 6, height: 6)
                            .frame(width: (i == index ? 18 : 6) + 14, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: food.name))
                    .accessibilityAddTraits(i == index ? .isSelected : [])
                }
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.3, dampingFraction: 0.8), value: index)
        .frame(maxWidth: .infinity)
    }

    /// The lifted item: Vision cutout (soft glow + shadow) when available, otherwise the rounded cropped tile.
    @ViewBuilder
    private func subject(_ food: PlateFood) -> some View {
        if food.box == nil {
            Image(systemName: food.isDrink ? "cup.and.saucer.fill" : "fork.knife")
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.opacity(0.12), in: Circle())
        } else {
            let tile = tiles[food.id]
            let cutout = cutouts[food.id]
            ZStack {
                if let tile {
                    Image(uiImage: tile)
                        .resizable()
                        .scaledToFill()
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.4), lineWidth: 1))
                        .shadow(color: .black.opacity(0.4), radius: 16, y: 10)
                        .opacity(cutout == nil ? 1 : 0)
                }
                if let cutout {
                    Image(uiImage: cutout)
                        .resizable()
                        .scaledToFit()
                        .shadow(color: .white.opacity(0.4), radius: 10)
                        .shadow(color: .black.opacity(0.45), radius: 18, y: 12)
                        .transition(.opacity)
                }
            }
        }
    }

    // MARK: Nutrition card

    private func nutritionCard(_ food: PlateFood) -> some View {
        let d = draft(food)
        let n = food.nutrition(d)
        let kcal = Int(n.kcal.rounded())
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: food.displayName(d))
                    .font(TTFont.workSans(20, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Spacer(minLength: 8)
                LiquidToggle(isOn: Binding(get: { isIncluded(food) }, set: { setIncluded(food, $0) }))
                    .frame(minWidth: 52, minHeight: 44)
                    .accessibilityLabel("Include in meal")
            }

            HStack(alignment: .center, spacing: 8) {
                Text("\(kcal) kcal")
                    .font(TTFont.workSans(26, weight: .semibold))
                    .foregroundStyle(TTColor.actionOrange)
                Text(verbatim: "·").foregroundStyle(.white.opacity(0.5))
                Text(verbatim: "~\(food.amountText(d.amount))")
                    .font(TTFont.workSans(16, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                Spacer(minLength: 8)
            }
            .opacity(d.included ? 1 : 0.45)

            if let impact = goalImpactText(kcal: kcal, protein: n.p) {
                Text(impact)
                    .font(TTFont.workSans(13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                macroPill("Protein", n.p)
                macroPill("Carbs", n.c)
                macroPill("Fat", n.f)
            }
            .opacity(d.included ? 1 : 0.45)

            if food.variantNames.count > 1 {
                chipRow {
                    ForEach(Array(food.variantNames.enumerated()), id: \.offset) { i, title in
                        chip(Text(verbatim: title), selected: d.variant == i) { setVariant(food, i) }
                    }
                }
            }

            if let profile = food.profile {
                chipRow {
                    ForEach(Array(profile.options.enumerated()), id: \.offset) { i, option in
                        chip(Text(option.title), selected: d.modifier == i) { setModifier(food, i) }
                    }
                }
            }

            portionSlider(food, d)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.13).opacity(0.95), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 22, y: 12)
    }

    private func macroPill(_ title: LocalizedStringKey, _ value: Double) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(TTFont.workSans(11, weight: .regular))
                .foregroundStyle(.white.opacity(0.6))
            Text(verbatim: "\(Self.gramsText(value)) g")
                .font(TTFont.workSans(15, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func chipRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { content() }
        }
    }

    private func chip(_ title: Text, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            title
                .font(TTFont.workSans(13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(selected ? TTColor.actionOrange : Color.white.opacity(0.1), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func portionSlider(_ food: PlateFood, _ d: Draft) -> some View {
        let binding = Binding<Double>(
            get: { min(food.sliderMax, max(food.sliderMin, draft(food).amount)) },
            set: { newValue in
                var updated = draft(food)
                updated.amount = min(food.sliderMax, max(food.sliderMin, newValue))
                drafts[food.id] = updated
            }
        )

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Portion")
                    .font(TTFont.workSans(13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                Text("Slide dial up or down")
                    .font(TTFont.workSans(11, weight: .regular))
                    .foregroundStyle(.white.opacity(0.38))
            }
            Spacer(minLength: 8)
            PortionCrownCapsule(
                value: binding,
                range: food.sliderMin...food.sliderMax,
                step: food.sliderStep,
                displayText: food.amountText(d.amount),
                onEditingChanged: { editing in
                    isScrubbingPortion = editing
                }
            )
        }
        .accessibilityElement(children: .contain)
    }

    /// One local line from the calories left today: what this food does to the goal, plus its protein.
    private func goalImpactText(kcal: Int, protein: Double) -> String? {
        let goal = store.currentTrainee?.dailyCalorieTarget ?? 0
        guard goal > 0, let traineeId = store.currentTrainee?.id else { return nil }
        let eaten = store.meals(for: traineeId, on: Date()).filter { !$0.isPlanned }.reduce(0) { $0 + $1.macros.calories }
        let left = goal - eaten
        let p = Int(protein.rounded())
        if left > 0, kcal <= left {
            return String(format: String(localized: "Fits your %@ kcal left · +%lldg protein"), left.formatted(), p)
        } else if left > 0 {
            return String(format: String(localized: "%lld%% of your remaining calories · +%lldg protein"),
                          Int((Double(kcal) / Double(left) * 100).rounded()), p)
        } else {
            return String(format: String(localized: "%@ kcal over your goal · +%lldg protein"), (kcal - left).formatted(), p)
        }
    }

    private static func gramsText(_ v: Double) -> String {
        let r = (v * 10).rounded() / 10
        return r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)
    }

    // MARK: Draft edits

    private func setIncluded(_ food: PlateFood, _ value: Bool) {
        var d = draft(food); d.included = value
        withAnimation(.easeInOut(duration: 0.2)) { drafts[food.id] = d }
    }

    private func setVariant(_ food: PlateFood, _ index: Int) {
        var d = draft(food); d.variant = index
        withAnimation(.easeInOut(duration: 0.2)) { drafts[food.id] = d }
    }

    private func setModifier(_ food: PlateFood, _ index: Int) {
        var d = draft(food); d.modifier = index
        withAnimation(.easeInOut(duration: 0.2)) { drafts[food.id] = d }
    }

    // MARK: Focus actions

    private func select(_ food: PlateFood) {
        logError = nil
        prepare(food)
        lifted = false
        focusID = food.id
        Task { @MainActor in
            await Task.yield()
            withAnimation(liftAnimation) { lifted = true }
        }
    }

    /// Previous / next food, without leaving the focus view.
    private func move(_ delta: Int) {
        guard let id = focusID, let index = foods.firstIndex(where: { $0.id == id }) else { return }
        let next = index + delta
        guard foods.indices.contains(next) else { return }
        prepare(foods[next])
        swipeDirection = delta
        withAnimation(liftAnimation) { focusID = foods[next].id }
    }

    /// Jumps straight to the food at `index` (a tap on its page dot).
    private func jump(to index: Int) {
        guard let id = focusID, let current = foods.firstIndex(where: { $0.id == id }),
              index != current, foods.indices.contains(index) else { return }
        prepare(foods[index])
        swipeDirection = index > current ? 1 : -1
        withAnimation(liftAnimation) { focusID = foods[index].id }
    }

    private func closeFocus() {
        withAnimation(liftAnimation) { lifted = false }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 220 : 400))
            if !lifted { focusID = nil }
        }
    }

    /// Crops the tile right away (cheap) and tries a Vision cutout once per food (cached for instant re-taps).
    private func prepare(_ food: PlateFood) {
        guard let photo, let box = food.box, let cg = photo.cgImage else { return }
        if tiles[food.id] == nil, let crop = cg.cropping(to: Self.cropPixels(box, imageWidth: cg.width, imageHeight: cg.height)) {
            tiles[food.id] = UIImage(cgImage: crop)
        }
        guard !cutoutTried.contains(food.id), let tile = tiles[food.id]?.cgImage else { return }
        cutoutTried.insert(food.id)
        let id = food.id
        Task {
            if let out = await Self.liftSubject(from: tile) {
                withAnimation(.easeInOut(duration: 0.25)) { cutouts[id] = UIImage(cgImage: out) }
            }
        }
    }

    /// Where the lifted item starts (its spot on the photo) and where it comes to rest (centred, above the pager and card).
    private func focusGeometry(_ food: PlateFood, size: CGSize, imgRect: CGRect) -> FocusGeometry {
        let slotW = min(size.width - 80, 280)
        let slotH = min(size.height * 0.24, 190)
        let startY = topInset + 4
        let center = CGPoint(x: size.width / 2, y: startY + slotH / 2)
        let slotBottom = startY + slotH

        guard let box = food.box else {
            let dst = CGRect(x: center.x - 50, y: center.y - 50, width: 100, height: 100)
            return FocusGeometry(src: dst.insetBy(dx: 25, dy: 25), dst: dst, slotBottom: slotBottom)
        }
        let src = Self.mapped(Self.paddedBox(box), into: imgRect)
        let scale = min(slotW / max(src.width, 1), slotH / max(src.height, 1), 3)
        let w = src.width * scale, h = src.height * scale
        let dst = CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
        return FocusGeometry(src: src, dst: dst, slotBottom: slotBottom)
    }

    // MARK: Flow

    private func start(with image: UIImage) {
        analysisTask?.cancel()
        closeFocusImmediately()
        foods = []
        drafts = [:]
        tiles = [:]; cutouts = [:]; cutoutTried = []
        dotsShown = false
        logError = nil
        phase = .analyzing
        analysisTask = Task {
            let normalized = await Task.detached(priority: .userInitiated) { Self.normalized(image) }.value
            guard !Task.isCancelled else { return }
            photo = normalized
            do {
                let result = try await store.analyzeMealPhotos([normalized])
                guard !Task.isCancelled else { return }
                let items = result.items ?? []
                if result.isFood == false || items.isEmpty {
                    let note = (result.message ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    phase = .failed(note.isEmpty ? String(localized: "We couldn’t find any food in this photo.") : note)
                    return
                }
                let list = items.enumerated().map { PlateFood(id: $0.offset, item: $0.element) }
                foods = list
                drafts = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0.makeDraft()) })
                phase = .explore
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
                dotsShown = true
            } catch {
                guard !Task.isCancelled else { return }
                let text = error.localizedDescription
                phase = .failed(text.isEmpty ? String(localized: "Couldn’t analyze this photo.") : text)
            }
        }
    }

    private func resetToPick() {
        analysisTask?.cancel()
        closeFocusImmediately()
        photo = nil
        foods = []
        drafts = [:]
        tiles = [:]; cutouts = [:]; cutoutTried = []
        dotsShown = false
        logError = nil
        phase = .pick
    }

    private func closeFocusImmediately() {
        lifted = false
        focusID = nil
    }

    // MARK: Logging (only the foods that are included)

    private func logSelected() {
        let kept = includedFoods
        guard !kept.isEmpty, !logging, let photo else { return }
        logging = true
        logError = nil
        func r1(_ v: Double) -> Double { (v * 10).rounded() / 10 }

        var bodies: [MealItemBody] = []
        var total = NutNutrition()
        var grams = 0.0
        var anyEstimate = false
        for food in kept {
            let d = draft(food)
            let n = food.nutrition(d)
            let trust = food.trust(d)
            total.kcal += n.kcal; total.p += n.p; total.c += n.c; total.f += n.f
            grams += d.amount
            if trust != .verifiedLabel { anyEstimate = true }
            let isOriginal = d.variant == 0
            bodies.append(MealItemBody(
                name: food.displayName(d),
                searchKey: isOriginal ? food.item.searchKey : nil,
                category: food.kind.rawValue,
                grams: r1(d.amount),
                portionLabel: food.portionLabel(d),
                modifierLabel: food.profile.map { $0.options[min(d.modifier, $0.options.count - 1)].token },
                calories: Int(n.kcal.rounded()), proteinG: r1(n.p), carbsG: r1(n.c), fatG: r1(n.f),
                fiberG: n.fiber > 0 ? r1(n.fiber) : nil,
                trustSource: trust.rawValue,
                confidence: isOriginal ? food.item.confidence : nil
            ))
        }
        let names = bodies.map(\.name).joined(separator: ", ")
        let name = names.count > 60 ? String(names.prefix(57)) + "…" : names
        let detail = bodies.count == 1
            ? kept[0].amountText(draft(kept[0]).amount)
            : String(format: String(localized: "%lld items"), bodies.count)
        let meal = Meal(
            id: UUID().uuidString,
            traineeId: store.currentTrainee?.id ?? "",
            name: name,
            eatenAt: Date(),
            portionGrams: max(1, grams),
            macros: MacroEstimate(calories: Int(total.kcal.rounded()), protein: r1(total.p), carbs: r1(total.c), fat: r1(total.f)),
            source: "photo",
            isEstimate: anyEstimate,
            status: "eaten",
            kind: bodies.count == 1 ? kept[0].kind.rawValue : NutKind.plate.rawValue,
            detail: detail.isEmpty ? nil : detail
        )
        let callback = onLogged
        Task {
            do {
                // Uploads the photo, then saves the meal with only the kept foods. The caller shows the popup.
                let saved = try await store.saveMeal(meal, photo: photo, items: bodies, announces: false)
                logging = false
                NotificationCenter.default.post(name: .ttMealSaved, object: nil)
                dismiss()
                try? await Task.sleep(for: .milliseconds(450))
                callback?(saved)
            } catch {
                logging = false
                let text = error.localizedDescription
                logError = text.isEmpty ? String(localized: "Couldn’t save entry") : text
            }
        }
    }

    // MARK: Geometry & imaging helpers

    /// Exact aspect-fit rect of an image inside a container (what `scaledToFit` draws).
    static func displayedImageRect(imageSize: CGSize, in container: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, container.width > 0, container.height > 0 else { return container }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: container.midX - size.width / 2, y: container.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// Normalized rect → points inside the displayed image.
    private static func mapped(_ box: CGRect, into img: CGRect) -> CGRect {
        CGRect(
            x: img.minX + box.minX * img.width,
            y: img.minY + box.minY * img.height,
            width: box.width * img.width,
            height: box.height * img.height
        )
    }

    /// +6% breathing room on each side, clamped to the photo.
    private static func paddedBox(_ box: CGRect) -> CGRect {
        box.insetBy(dx: -box.width * 0.06, dy: -box.height * 0.06).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    private static func cropPixels(_ box: CGRect, imageWidth: Int, imageHeight: Int) -> CGRect {
        let p = paddedBox(box)
        let w = CGFloat(imageWidth), h = CGFloat(imageHeight)
        return CGRect(x: p.minX * w, y: p.minY * h, width: p.width * w, height: p.height * h).integral
            .intersection(CGRect(x: 0, y: 0, width: w, height: h))
    }

    /// Keeps tiny foods tappable (44 × 44 pt minimum).
    private static func minimumTapRect(_ r: CGRect) -> CGRect {
        let w = max(r.width, 44), h = max(r.height, 44)
        return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
    }

    /// Redraws the photo upright (`.up`) at no more than 2048 px so pixels and `box2d` share one coordinate space.
    nonisolated private static func normalized(_ image: UIImage, maxEdge: CGFloat = 2048) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let scale = min(1, maxEdge / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// On-device foreground isolation of one cropped tile. nil when Vision finds nothing usable (the tile is shown instead).
    nonisolated private static func liftSubject(from tile: CGImage) async -> CGImage? {
        await Task.detached(priority: .userInitiated) { () -> CGImage? in
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: tile, options: [:])
            do {
                try handler.perform([request])
                guard let result = request.results?.first, !result.allInstances.isEmpty else { return nil }
                let buffer = try result.generateMaskedImage(
                    ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: true
                )
                let ci = CIImage(cvPixelBuffer: buffer)
                guard let out = CIContext().createCGImage(ci, from: ci.extent), out.width >= 24, out.height >= 24 else { return nil }
                return out
            } catch {
                return nil
            }
        }.value
    }
}

// MARK: - Watch-crown portion capsule

private struct PortionCrownCapsule: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let displayText: String
    var onEditingChanged: (Bool) -> Void = { _ in }

    @State private var dragStartValue: Double?
    @State private var dialOffset: CGFloat = 0
    @State private var isDragging = false

    /// Points of vertical finger travel per `step` increment.
    private let pointsPerStep: CGFloat = 6

    var body: some View {
        HStack(spacing: 10) {
            Text(verbatim: displayText)
                .font(TTFont.workSans(15, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.12), value: value)
                .frame(minWidth: 62, alignment: .trailing)

            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 1, height: 22)

            crownDial
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 44)
        .background(Color.white.opacity(isDragging ? 0.14 : 0.08), in: Capsule())
        .overlay(
            Capsule()
                .stroke(isDragging ? TTColor.actionOrange.opacity(0.85) : Color.white.opacity(0.14), lineWidth: 1)
        )
        .contentShape(Capsule())
        .highPriorityGesture(
            DragGesture(minimumDistance: 2)
                .onChanged { gesture in
                    if dragStartValue == nil {
                        dragStartValue = value
                        isDragging = true
                        onEditingChanged(true)
                    }
                    let dy = -gesture.translation.height
                    dialOffset = gesture.translation.height
                    let stepsDelta = (Double(dy / pointsPerStep)).rounded()
                    let raw = (dragStartValue ?? value) + stepsDelta * step
                    let snapped = range.lowerBound + ((raw - range.lowerBound) / step).rounded() * step
                    let clamped = min(range.upperBound, max(range.lowerBound, snapped))
                    if clamped != value {
                        value = clamped
                    }
                }
                .onEnded { _ in
                    dragStartValue = nil
                    isDragging = false
                    onEditingChanged(false)
                }
        )
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Portion")
        .accessibilityValue(displayText)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                value = min(range.upperBound, value + step)
            case .decrement:
                value = max(range.lowerBound, value - step)
            @unknown default:
                break
            }
        }
    }

    /// Vertical knurled watch-crown dialer that rolls up/down with the user's thumb.
    private var crownDial: some View {
        let tickSpacing: CGFloat = 5.5
        let phase = dialOffset.truncatingRemainder(dividingBy: tickSpacing)

        return ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isDragging ? TTColor.actionOrange.opacity(0.22) : Color.white.opacity(0.10))

            Canvas { ctx, size in
                let centerY = size.height / 2
                var y = phase - tickSpacing
                while y <= size.height + tickSpacing {
                    let dist = abs(y - centerY) / max(1, centerY)
                    let alpha = max(0.12, 1.0 - dist * 0.85)
                    let tickWidth = size.width * (0.48 + 0.24 * (1 - min(1, dist)))
                    let rect = CGRect(
                        x: (size.width - tickWidth) / 2,
                        y: y - 0.75,
                        width: tickWidth,
                        height: 1.5
                    )
                    let color = isDragging
                        ? TTColor.actionOrange.opacity(alpha)
                        : Color.white.opacity(alpha * 0.85)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 0.75), with: .color(color))
                    y += tickSpacing
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .frame(width: 26, height: 32)
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isDragging ? TTColor.actionOrange.opacity(0.6) : Color.white.opacity(0.15), lineWidth: 0.75)
        )
        .accessibilityHidden(true)
    }
}
