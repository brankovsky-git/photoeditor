import StoreKit
import SwiftUI

enum Plan: String, CaseIterable, Identifiable {
    case weekly, monthly, yearly
    var id: Self { self }
    var productID: String {
        switch self {
        case .weekly: AppConfig.weeklyProductID
        case .monthly: AppConfig.monthlyProductID
        case .yearly: AppConfig.yearlyProductID
        }
    }
    var unit: String { switch self { case .weekly: "week"; case .monthly: "month"; case .yearly: "year" } }
    var renews: String { switch self { case .weekly: "weekly"; case .monthly: "monthly"; case .yearly: "yearly" } }
    var weeks: Decimal { switch self { case .weekly: 1; case .monthly: Decimal(52) / 12; case .yearly: 52 } }
}

/// StoreKit 2 subscriptions: weekly, monthly, yearly.
@MainActor @Observable final class PurchaseManager {
    enum Outcome { case success, cancelled, pending, failed(String) }

    private(set) var isPro = false
    private(set) var products: [Plan: Product] = [:]
    /// Length of the free trial this person can get with each plan; no entry when there is none.
    private(set) var trials: [Plan: Int] = AppConfig.fallbackTrialDays
    @ObservationIgnored private var updates: Task<Void, Never>?

    func price(_ plan: Plan) -> String {
        // Real prices only together: never mix a localized price with a dollar fallback.
        if let p = products[plan] { return p.displayPrice }
        return (AppConfig.fallbackPrices[plan] ?? 0).formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
    }
    /// Plans to offer: everything until the store answers, then only what it really sells.
    var plans: [Plan] { products.isEmpty ? Plan.allCases : Plan.allCases.filter { products[$0] != nil } }

    /// How much cheaper a plan is than paying weekly, in whole percent.
    func saving(_ plan: Plan) -> Int? {
        func amount(_ p: Plan) -> Decimal? { products.isEmpty ? AppConfig.fallbackPrices[p] : products[p]?.price }
        guard plan != .weekly, let week = amount(.weekly), let own = amount(plan), week > 0 else { return nil }
        let percent = Int(NSDecimalNumber(decimal: (1 - own / (week * plan.weeks)) * 100).doubleValue.rounded(.down))
        return percent > 0 ? percent : nil
    }

    init() { start() }

    private func start() {
        #if DEBUG
        if DebugLaunch.value("pro") == "yes" { isPro = true; return }
        if DebugLaunch.value("trial") == "none" { trials = [:]; return }
        #endif
        updates = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let t) = update { await t.finish() }
                await self?.refresh()
            }
        }
        Task { await refresh(); await loadProduct() }
    }

    func loadProduct() async {
        if products.count < Plan.allCases.count, let loaded = try? await Product.products(for: Plan.allCases.map(\.productID)), !loaded.isEmpty {
            var found: [Plan: Product] = [:]
            for plan in Plan.allCases { found[plan] = loaded.first { $0.id == plan.productID } }
            products = found
        }
        await updateTrials()
    }

    private func updateTrials() async {
        guard !products.isEmpty else { return }      // not loaded yet: keep the fallback
        var found: [Plan: Int] = [:]
        for (plan, product) in products {
            guard let subscription = product.subscription, let offer = subscription.introductoryOffer, offer.paymentMode == .freeTrial,
                  await subscription.isEligibleForIntroOffer else { continue }
            let unit: Int
            switch offer.period.unit {
            case .day: unit = 1
            case .week: unit = 7
            case .month: unit = 30
            case .year: unit = 365
            @unknown default: unit = 1
            }
            found[plan] = offer.period.value * offer.periodCount * unit
        }
        trials = found
    }

    func refresh() async {
        #if DEBUG
        if DebugLaunch.value("pro") == "yes" { return }
        #endif
        var active = false
        for await e in Transaction.currentEntitlements {
            if case .verified(let t) = e, Plan.allCases.contains(where: { $0.productID == t.productID }), t.revocationDate == nil { active = true }
        }
        isPro = active
    }

    func purchase(_ plan: Plan) async -> Outcome {
        await loadProduct()
        guard let product = products[plan] else { return .failed("The subscription is not available right now. Please try again later.") }
        do {
            switch try await product.purchase() {
            case .success(.verified(let t)):
                await t.finish(); await refresh(); return .success
            case .success(.unverified): return .failed("The purchase could not be verified.")
            case .userCancelled: return .cancelled
            case .pending: return .pending
            @unknown default: return .cancelled
            }
        } catch { return .failed(error.localizedDescription) }
    }

    func restore() async -> Bool {
        try? await AppStore.sync()
        await refresh()
        return isPro
    }
}
