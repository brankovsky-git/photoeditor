import StoreKit
import UIKit

/// The system rating card. Asked for once, after the first free edit has been saved successfully.
@MainActor enum ReviewPrompt {
    private static let key = "reviewAsked"
    private static var askedNow = false

    static func askOnce() {
        guard !askedNow, !UserDefaults.standard.bool(forKey: key), !PaywallView.isVisible,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive })
        else { return }                 // not a good moment: the next successful save tries again
        askedNow = true
        UserDefaults.standard.set(true, forKey: key)
        AppStore.requestReview(in: scene)
    }
}
