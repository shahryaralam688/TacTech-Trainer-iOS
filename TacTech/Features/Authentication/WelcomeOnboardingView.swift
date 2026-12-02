import SwiftUI

struct OnboardingPage: Identifiable, Equatable {
    let id: Int
    let imageName: String
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
}

struct WelcomeOnboardingView: View {
    let onFinished: () -> Void
    var onSignIn: (() -> Void)? = nil

    @State private var currentIndex = 0

    private let pages: [OnboardingPage] = [
        OnboardingPage(
            id: 0,
            imageName: "OnboardingHero",
            title: "Train with Clarity",
            subtitle: "Real coaches, structured workouts, and daily accountability in one place."
        ),
        OnboardingPage(
            id: 1,
            imageName: "OnboardingWorkouts",
            title: "Built for Every Session",
            subtitle: "Follow your plan, track every set and rest timer, and stay in sync on Lock Screen & Apple Watch."
        ),
        OnboardingPage(
            id: 2,
            imageName: "OnboardingNutrition",
            title: "Smart Nutrition & AI Scan",
            subtitle: "Snap your plate to inspect macros, follow your coach's meal plan, and stay on target."
        )
    ]

    private var isLastPage: Bool {
        currentIndex >= pages.count - 1
    }

    var body: some View {
        ZStack {
            TabView(selection: $currentIndex) {
                ForEach(pages) { page in
                    OnboardingSlideView(page: page)
                        .tag(page.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()

            // Top dark vignette so status bar and Skip remain readable on every photo.
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Color.black.opacity(0.60), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 140)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
                Spacer()
            }

            VStack(spacing: 0) {
                // Top bar: trailing Skip button
                HStack {
                    Spacer()
                    Button(action: onFinished) {
                        Text("Skip")
                            .font(TTFont.workSans(15, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.85))
                            .padding(.horizontal, 12)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)

                Spacer()

                // Bottom controls: animated dots + full-width orange CTA + Sign In link
                VStack(spacing: 16) {
                    HStack(spacing: 8) {
                        ForEach(pages) { page in
                            let isActive = page.id == currentIndex
                            Capsule()
                                .fill(isActive ? TTColor.actionOrange : Color.white.opacity(0.35))
                                .frame(width: isActive ? 20 : 6, height: 6)
                        }
                    }
                    .animation(.spring(response: 0.3, dampingFraction: 0.8), value: currentIndex)
                    .padding(.bottom, 4)

                    Button(action: advance) {
                        Text(isLastPage ? "Get Started" : "Continue")
                            .font(TTFont.workSans(17, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                            .background(TTColor.actionOrange)
                            .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
                    }
                    .buttonStyle(TTPressStyle())

                    Button {
                        if let onSignIn {
                            onSignIn()
                        } else {
                            onFinished()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text("Already have an account?")
                                .foregroundStyle(Color.white.opacity(0.72))
                            Text("Sign in")
                                .foregroundStyle(TTColor.actionOrange)
                                .fontWeight(.semibold)
                        }
                        .font(TTFont.workSans(14, weight: .medium))
                        .frame(minHeight: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, TTSpace.screen)
                .padding(.bottom, 12)
            }
            .safeAreaPadding(.top)
            .safeAreaPadding(.bottom)
        }
        .background(Color(red: 13 / 255, green: 13 / 255, blue: 15 / 255).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .toolbar(.hidden, for: .navigationBar)
    }

    private func advance() {
        if currentIndex < pages.count - 1 {
            withAnimation(.easeInOut(duration: 0.28)) {
                currentIndex += 1
            }
        } else {
            onFinished()
        }
    }
}

private struct OnboardingSlideView: View {
    let page: OnboardingPage

    private let charcoalBottom = Color(red: 13 / 255, green: 13 / 255, blue: 15 / 255)

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Image(page.imageName)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.34),
                        .init(color: charcoalBottom.opacity(0.68), location: 0.60),
                        .init(color: charcoalBottom.opacity(0.96), location: 0.84),
                        .init(color: charcoalBottom, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(spacing: 12) {
                    Spacer()
                    Text(page.title)
                        .font(TTFont.workSans(32, weight: .bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.82)
                        .frame(maxWidth: .infinity)
                    Text(page.subtitle)
                        .font(TTFont.workSans(16, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.76))
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 210)
            }
        }
        .ignoresSafeArea()
    }
}

#Preview("Welcome Onboarding") {
    WelcomeOnboardingView(onFinished: {}, onSignIn: {})
}
