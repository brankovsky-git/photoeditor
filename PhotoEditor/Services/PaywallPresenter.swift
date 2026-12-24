import SwiftUI
import UIKit

/// Opens the paywall over whatever is on screen, so an unfinished edit stays untouched underneath.
@MainActor enum PaywallPresenter {
    static func present(_ purchases: PurchaseManager) {
        guard !PaywallView.isVisible,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              var top = scene.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        guard !(top is UIAlertController) else { return }       // a question is waiting for an answer

        weak var host: UIViewController?
        let screen = PaywallScreen { host?.dismiss(animated: true) }
            .environment(purchases)
            .tint(.lime)
            .dynamicTypeSize(...DynamicTypeSize.large)
        let vc = UIHostingController(rootView: screen)
        host = vc
        vc.modalPresentationStyle = .fullScreen
        vc.overrideUserInterfaceStyle = .dark
        vc.view.backgroundColor = .black
        top.present(vc, animated: true)
    }
}
