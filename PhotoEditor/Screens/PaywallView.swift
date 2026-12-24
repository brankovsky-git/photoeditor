import SwiftUI

/// Full-screen wrapper used from Home, Settings and the editor.
struct PaywallScreen: View {
    let onClose: () -> Void
    var body: some View {
        GeometryReader { geo in
            PaywallView(onClose: onClose).environment(\.metrics, UIMetrics(size: geo.size))
        }
        .background { AppBackground() }
    }
}

struct PaywallView: View {
    /// The rating card waits while a paywall is open.
    @MainActor static var isVisible = false

    @Environment(\.metrics) private var m
    @Environment(\.openURL) private var openURL
    @Environment(PurchaseManager.self) private var purchases
    var dot: Int?
    let onClose: () -> Void
    @State private var plan = AppConfig.defaultPlan
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        StoryLayout(image: "onb_1", focus: UnitPoint(x: 0.5, y: 0.35), kicker: "GET PRO", line1: "Every photo,", line2: "fully yours",
                    dot: dot, onClose: onClose) {
            VStack(alignment: .leading, spacing: m.s(m.isShort ? 5 : 8)) {
                feature("ic_retouch", "Retouch, Teeth Whitening & Tan")
                feature("ic_remove", "Object & People Remover")
                feature("ic_background", "Change Background")
                feature("ic_light", "Studio Light & VHS")
            }
        } actions: {
            VStack(spacing: m.s(10)) {
                HStack(spacing: m.s(8)) { ForEach(purchases.plans) { planCell($0) } }
                    .disabled(busy)
                    .padding(.bottom, m.s(m.isShort ? 0 : 4))
                MainButton(title: trial.map { "Start \($0)-Day Free Trial" } ?? "Continue",
                           arrow: true, radius: 16, busy: busy, animated: true, action: buy).disabled(busy).accessibilityIdentifier("buy")
                VStack(spacing: 0) {
                    Text(terms).jakarta(11, .medium).foregroundStyle(.cream.opacity(0.8)).lineLimit(1).minimumScaleFactor(0.8)
                        .accessibilityIdentifier("planTerms")
                    HStack(spacing: m.s(5)) {
                        link("Restore") { Task { await restore() } }
                        Text("·")
                        link("Terms") { openURL(AppConfig.termsURL) }
                        Text("·")
                        link("Privacy") { openURL(AppConfig.privacyURL) }
                    }
                    .mono(9).foregroundStyle(.muted)
                }
            }
        }
        .alert("Photo Editor Pro", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { if purchases.isPro { onClose() } }
        } message: { Text(message ?? "") }
        .onAppear { Self.isVisible = true }
        .onDisappear { Self.isVisible = false }
        .task {
            await purchases.loadProduct()
            if !purchases.plans.contains(plan), let first = purchases.plans.first { plan = first }
        }
    }

    /// The paid tools (`EditorTool.isPro`), with the icons they have in the editor.
    private func feature(_ icon: String, _ title: String) -> some View {
        HStack(spacing: m.s(9)) {
            Icon(icon, 16).foregroundStyle(.lime)
            Text(title).jakarta(13, .semiBold).foregroundStyle(.cream).lineLimit(1).minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }
    private static func dayCount(_ n: Int) -> String { n == 1 ? "1 day" : "\(n) days" }

    private var trial: Int? { purchases.trials[plan] }

    /// What is charged and when, always next to the button.
    private var terms: String {
        let price = "\(purchases.price(plan))/\(plan.unit)"
        if let trial { return "\(Self.dayCount(trial)) free, then \(price). Cancel anytime" }
        return "\(price), renews \(plan.renews). Cancel anytime"
    }

    private func planCell(_ p: Plan) -> some View {
        let on = p == plan
        let note = purchases.trials[p].map { "\(Self.dayCount($0)) free" } ?? purchases.saving(p).map { "Save \($0)%" } ?? "Flexible"
        return Button {
            Haptics.tap()
            withAnimation(.snappy(duration: 0.2)) { plan = p }
        } label: {
            VStack(spacing: m.s(m.isShort ? 2 : 4)) {
                Text(p.renews.uppercased()).mono(9, .medium).tracking(0.6).foregroundStyle(on ? .lime : .muted)
                Text(purchases.price(p)).jakarta(16, .bold).foregroundStyle(.cream)
                Text(note).jakarta(10, .medium).foregroundStyle(on ? .lime : .muted)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, m.s(6)).padding(.vertical, m.s(m.isShort ? 7 : 11))
            .frame(maxWidth: .infinity)
            .background(on ? Color.lime.opacity(0.1) : Color.fill, in: .rect(cornerRadius: m.s(16), style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: m.s(16), style: .continuous).strokeBorder(on ? Color.lime : Color.hairline, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("plan_\(p.rawValue)")
    }

    private func link(_ t: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(t).tracking(0.36).padding(.horizontal, 6).frame(minHeight: m.isShort ? 28 : 34).contentShape(Rectangle()) }.buttonStyle(PressStyle())
    }

    private func buy() {
        Haptics.tap()
        busy = true
        Task {
            let r = await purchases.purchase(plan)
            busy = false
            switch r {
            case .success: Haptics.success(); onClose()
            case .cancelled: break
            case .pending: message = "Your purchase is waiting for approval."
            case .failed(let t): Haptics.error(); message = t
            }
        }
    }
    private func restore() async {
        busy = true
        let ok = await purchases.restore()
        busy = false
        message = ok ? "Your subscription is active again." : "No active subscription was found for this Apple Account."
    }
}
