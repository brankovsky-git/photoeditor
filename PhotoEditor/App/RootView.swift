import SwiftUI

/// Splash → onboarding → app. Also measures the window once and publishes `UIMetrics` to every screen.
struct RootView: View {
    enum Phase { case splash, onboarding, main }

    @AppStorage("hasOnboarded") private var hasOnboarded = false
    @State private var phase: Phase = .splash

    @Environment(\.scenePhase) private var scenePhase
    @Environment(PurchaseManager.self) private var purchases
    @State private var leftApp = false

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
