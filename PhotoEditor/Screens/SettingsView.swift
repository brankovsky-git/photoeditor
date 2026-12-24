import SwiftUI

struct SettingsView: View {
    @Environment(\.metrics) private var m
    @Environment(\.openURL) private var openURL
    @Environment(PurchaseManager.self) private var purchases
    let back: () -> Void
    @State private var showPaywall = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Settings", back: back) { Color.clear.frame(width: 44, height: 44) }.padding(.horizontal, m.margin)
            ScrollView {
                VStack(spacing: m.s(18)) {
                    if !purchases.isPro { proCard }
                    VStack(spacing: 0) {
                        Rectangle().fill(Color.hairline).frame(height: 1)
                        row("Contact Us", "ic_info") {
                            if let u = URL(string: "mailto:\(AppConfig.supportEmail)?subject=Photo%20Editor") {
                                openURL(u) { ok in if !ok { message = "Write to us at \(AppConfig.supportEmail)" } }
                            }
                        }
                        row("Rate Us", "ic_star") { openURL(AppConfig.reviewURL) }
                        row("Share app", "ic_share") { SharePresenter.share(link: AppConfig.storeURL) }
                        row("Terms of Use", "ic_lock") { openURL(AppConfig.termsURL) }
                        row("Privacy Policy", "ic_lock") { openURL(AppConfig.privacyURL) }
                        row("Restore Purchases", "ic_download") {
                            Task { message = await purchases.restore() ? "Your subscription is active again." : "No active subscription was found for this Apple Account." }
                        }
                    }
                }
                .padding(.top, m.s(18))
                .frame(maxWidth: m.isRegular ? m.s(520) : .infinity)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, m.margin)
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            Text("PHOTO EDITOR").mono(7.5).tracking(0.6).foregroundStyle(.dim).padding(.vertical, m.s(10))
        }
        .fullScreenCover(isPresented: $showPaywall) { PaywallScreen { showPaywall = false } }
        .alert(AppConfig.appName, isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK") {} } message: { Text(message ?? "") }
    }

    private var proCard: some View {
        HStack(spacing: m.s(8)) {
            VStack(alignment: .leading, spacing: m.s(3)) {
                Text("Unlock every tool").jakarta(17, .bold).tracking(-0.25).foregroundStyle(.ink)
                Text("Retouch, remove, studio light, new backgrounds and more.").jakarta(10).foregroundStyle(Color.ink.opacity(0.62)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button { showPaywall = true } label: {
                Text("Get Pro").jakarta(11, .extraBold).foregroundStyle(.cream).lineLimit(1).fixedSize()
                    .padding(.horizontal, m.s(15)).frame(height: max(44, m.s(42))).background(.ink, in: Capsule())
            }
            .buttonStyle(PressStyle()).accessibilityIdentifier("getPro")
        }
        .padding(.leading, m.s(18)).padding(.trailing, m.s(17))
        .frame(minHeight: m.s(78))
        .background {
            Color.lime.overlay(alignment: .topTrailing) {
                Circle().stroke(Color.ink.opacity(0.12)).frame(width: m.s(120), height: m.s(120)).offset(x: m.s(36), y: -m.s(44))
            }
        }
        .clipShape(.rect(cornerRadius: m.s(22), style: .continuous))
    }

    private func row(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: m.s(12)) {
                Icon(icon, 16).foregroundStyle(.muted).frame(width: m.s(32), height: m.s(32))
                    .background(Color.fill, in: .rect(cornerRadius: m.s(10), style: .continuous))
                Text(title).jakarta(12, .semiBold).foregroundStyle(.cream)
                Spacer()
                Icon("ic_chevron", 15).foregroundStyle(.dim)
            }
            .frame(height: m.s(m.isShort ? 54 : 60)).contentShape(Rectangle())
            .overlay(alignment: .bottom) { Rectangle().fill(Color.hairline).frame(height: 1) }
        }
        .buttonStyle(PressStyle())
    }
}
