import Foundation

/// Everything you are likely to change before release lives here.
enum AppConfig {
    static let appName = "Photo Editor"
    // Subscriptions: create the same three products, in one subscription group, in App Store Connect.
    static let weeklyProductID = "com.appfactory.photoeditor.pro.weekly"
    static let monthlyProductID = "com.appfactory.photoeditor.pro.monthly"
    static let yearlyProductID = "com.appfactory.photoeditor.pro.yearly"
    /// Selected when the paywall opens.
    static let defaultPlan = Plan.weekly
    /// Shown in US dollars until StoreKit returns the real localized prices.
    static let fallbackPrices: [Plan: Decimal] = [.weekly: Decimal(string: "6.99")!, .monthly: Decimal(string: "14.99")!, .yearly: Decimal(string: "39.99")!]
    /// Free trial shown until StoreKit answers. After that the paywall shows the introductory offer that is really
    /// configured in App Store Connect, or no trial at all (none configured, or this person has already used it).
    static let fallbackTrialDays: [Plan: Int] = [.weekly: 3]
    /// Seconds inside the app (after onboarding) before the system rating card.
    static let reviewDelay = 60

    // TODO: replace the four values below with your own before submitting to the App Store.
    static let appStoreID = "0000000000"
    static let supportEmail = "support@example.com"
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static let privacyURL = URL(string: "https://example.com/privacy")!

    static var storeURL: URL { URL(string: "https://apps.apple.com/app/id\(appStoreID)")! }
    static var reviewURL: URL { URL(string: "https://apps.apple.com/app/id\(appStoreID)?action=write-review")! }
}
