import StoreKit
import SwiftUI

/// Splash → onboarding → app. Also measures the window once and publishes `UIMetrics` to every screen.
struct RootView: View {
    enum Phase { case splash, onboarding, main }

    @AppStorage("hasOnboarded") private var hasOnboarded = false
    @State private var phase: Phase = .splash

    @Environment(\.scenePhase) private var scenePhase
    @Environment(PurchaseManager.self) private var purchases
    @State private var leftApp = false
    @AppStorage("reviewAsked") private var reviewAsked = false
    @State private var secondsInApp = UserDefaults.standard.integer(forKey: "secondsInApp")
    @State private var askedNow = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                AppBackground()
                switch phase {
                case .splash: SplashView()
                case .onboarding: OnboardingView { finishOnboarding() }.transition(.opacity)
                case .main: HomeView().transition(.opacity)
                }
            }
            .environment(\.metrics, UIMetrics(size: geo.size))
        }
        .task { await start() }
        .task(id: phase == .main && scenePhase == .active) { await askForReview() }
        .onChange(of: scenePhase) { _, now in
            if now == .background { leftApp = true }
            if now == .active, leftApp { leftApp = false; Task { await offerSubscription() } }
        }
    }

    /// Back from the Home Screen, another app or the lock screen: without a subscription the paywall opens.
    /// Control Center and system questions only make the app inactive, so they do not count.
    private func offerSubscription() async {
        guard phase == .main else { return }
        await purchases.refresh()       // it may have been bought or have expired meanwhile
        guard !purchases.isPro, scenePhase == .active else { return }
        PaywallPresenter.present(purchases)
    }

    /// Asks for a rating once, after a minute spent inside the app. Onboarding and background time do not count,
    /// a shorter visit is continued by the next one, and the card never covers the paywall.
    private func askForReview() async {
        guard phase == .main, scenePhase == .active, !reviewAsked, !askedNow else { return }
        while secondsInApp < AppConfig.reviewDelay || PaywallView.isVisible {
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { return }
            if secondsInApp < AppConfig.reviewDelay {
                secondsInApp += 1
                UserDefaults.standard.set(secondsInApp, forKey: "secondsInApp")
            }
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) else { return }
        askedNow = true
        reviewAsked = true
        AppStore.requestReview(in: scene)
    }

    private func start() async {
        #if DEBUG
        if let s = DebugLaunch.start {
            if s == "splash" { return }
            phase = s.hasPrefix("onboarding") || s == "onboardingPaywall" ? .onboarding : .main
            return
        }
        #endif
        try? await Task.sleep(for: .seconds(1.4))
        withAnimation(.easeInOut(duration: 0.35)) { phase = hasOnboarded ? .main : .onboarding }
    }

    private func finishOnboarding() {
        hasOnboarded = true
        withAnimation(.easeInOut(duration: 0.35)) { phase = .main }
    }
}

struct SplashView: View {
    @Environment(\.metrics) private var m
    var body: some View {
        VStack(spacing: m.s(22)) {
            Image("app_logo").resizable()
                .frame(width: m.s(110), height: m.s(110))
                .clipShape(.rect(cornerRadius: m.s(25), style: .continuous))
                .shadow(color: .lime.opacity(0.45), radius: m.s(8))
            Text(AppConfig.appName).jakarta(27, .extraBold).tracking(0.5).foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            ProgressView().controlSize(.large).tint(.white).padding(.bottom, m.s(48))
        }
        .accessibilityIdentifier("splash")
    }
}
