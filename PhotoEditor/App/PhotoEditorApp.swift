import SwiftUI

@main
struct PhotoEditorApp: App {
    @State private var store: ProjectStore
    @State private var purchases = PurchaseManager()

    init() {
        FontLoader.registerBundledFonts()
        #if DEBUG
        _store = State(initialValue: DebugLaunch.makeStore())
        #else
        _store = State(initialValue: ProjectStore())
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(purchases)
                .preferredColorScheme(.dark)
                .tint(.lime)
                .dynamicTypeSize(...DynamicTypeSize.large)
        }
    }
}
