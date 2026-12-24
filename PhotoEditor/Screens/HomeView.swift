import SwiftUI

enum Route: Hashable { case projects, settings }

struct HomeView: View {
    @Environment(\.metrics) private var m
    @Environment(ProjectStore.self) private var store
    @Environment(PurchaseManager.self) private var purchases
    @State private var path: [Route] = []
    @State private var flow: StudioFlow.Start?
    @State private var showPaywall = false
    @State private var dialog: Dialog?

    enum Dialog { case source, photosDenied }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .background { AppBackground() }
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Route.self) { r in
                    Group {
                        switch r {
                        case .projects: ProjectsView(path: $path) { flow = .project($0) }
                        case .settings: SettingsView { path.removeLast() }
                        }
                    }
                    .background { AppBackground() }
                    .toolbar(.hidden, for: .navigationBar)
                }
        }
        .modalLayer(dialog == .source, alignment: .bottom, onDismiss: { dialog = nil }) {
            MenuCard(title: "Start something new", items: [
                MenuItem(title: "Choose from gallery", icon: "ic_frame") { dialog = nil; openGallery() },
                MenuItem(title: "Take a photo", icon: "ic_camera") { dialog = nil; flow = .camera },
            ], onCancel: { dialog = nil })
        }
        .modalLayer(dialog == .photosDenied, onDismiss: { dialog = nil }) {
            PermissionDialog(kind: .photos) { dialog = nil }
        }
        .fullScreenCover(item: $flow) { StudioFlow(start: $0) { flow = nil } }
        .fullScreenCover(isPresented: $showPaywall) { PaywallScreen { showPaywall = false } }
        #if DEBUG
        .onAppear(perform: applyDebugStart)
        #endif
    }

    // MARK: Content

    private var width: CGFloat { min(m.size.width - 2 * m.margin, 1120) }
    private var columns: Int { m.isRegular ? max(4, Int(width / 165)) : 3 }
    private var gap: CGFloat { m.s(10) }

    private var content: some View {
        VStack(spacing: 0) {
            HStack(spacing: m.s(8)) {
                Text("Home").jakarta(24, .extraBold).foregroundStyle(.cream).accessibilityAddTraits(.isHeader)
                Spacer()
                if !purchases.isPro {
                    Button { showPaywall = true } label: {
                        HStack(spacing: m.s(4)) { Icon("ic_crown", 20); Text("Pro").jakarta(13, .medium) }
                            .foregroundStyle(.ink).padding(.horizontal, m.s(10)).frame(height: max(44, m.s(44))).background(.lime, in: Capsule())
                    }
                    .buttonStyle(PressStyle()).accessibilityIdentifier("pro")
                }
                CircleButton(icon: "ic_gear", label: "Settings") { path.append(.settings) }.accessibilityIdentifier("settings")
            }
            .padding(.top, m.s(8))
            .frame(width: width)

            if store.projects.isEmpty {
                VStack(spacing: 0) { hero; projectsTitle; empty }.frame(width: width)
            } else {
                ScrollView {
                    VStack(spacing: 0) { hero; projectsTitle; grid }
                        .frame(width: width).frame(maxWidth: .infinity)
                        .padding(.bottom, m.s(80))
                }
                .scrollIndicators(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomTrailing) {
            CircleButton(icon: "ic_plus", label: "New project", filled: true) { dialog = .source }
                .accessibilityIdentifier("add")
                .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
                .padding(.trailing, m.isRegular ? max(m.margin, (m.size.width - width) / 2) : m.margin).padding(.bottom, m.s(24))
        }
    }

    private var hero: some View {
        FocalImage(name: "home_hero", focus: UnitPoint(x: 0.5, y: m.isRegular ? 0.27 : 0.302))
            .overlay(LinearGradient(stops: [.init(color: .ink.opacity(0.9), location: 0), .init(color: .ink.opacity(0.55), location: 0.52), .init(color: .ink.opacity(0.05), location: 1)], startPoint: .leading, endPoint: .trailing))
            .overlay(LinearGradient(stops: [.init(color: .ink.opacity(0.06), location: 0.18), .init(color: .ink.opacity(0.8), location: 1)], startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .bottom) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("YOUR STUDIO").mono(9, .medium).tracking(1).foregroundStyle(.lime)
                        VStack(alignment: .leading, spacing: -m.s(6)) {
                            Text("Your photos,").serif(31).foregroundStyle(.cream)
                            Text("your magic.").serif(31, italic: true).foregroundStyle(.lime)
                        }
                        .lineLimit(1).fixedSize()
                    }
                    Spacer(minLength: 8)
                    Button(action: openGallery) {
                        HStack(spacing: m.s(9)) { Icon("ic_sparkle_fill", 18); Text("Edit photo").jakarta(12, .extraBold).lineLimit(1) }
                            .foregroundStyle(.ink).padding(.horizontal, m.s(14)).frame(height: max(42, m.s(42))).background(.lime, in: Capsule())
                    }
                    .buttonStyle(PressStyle()).accessibilityIdentifier("editPhoto").padding(.bottom, m.s(4))
                }
                .padding(m.s(16)).padding(.bottom, -m.s(4))
            }
            .frame(height: m.isRegular ? m.s(250) : m.s(204))
            .clipShape(.rect(cornerRadius: m.s(28), style: .continuous))
            .padding(.top, m.s(18))
    }

    private var projectsTitle: some View {
        HStack(alignment: .center) {
            Text("Projects").jakarta(16, .bold).foregroundStyle(.cream).accessibilityAddTraits(.isHeader)
            Spacer()
            Button { path.append(.projects) } label: {
                Text("SEE ALL").mono(8).foregroundStyle(.lime).padding(.vertical, m.s(12)).padding(.leading, m.s(20)).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle()).accessibilityIdentifier("seeAll")
        }
        .padding(.top, m.s(22))
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: columns), spacing: gap) {
            ForEach(store.projects.prefix(columns * (m.isRegular ? 3 : 2))) { p in
                Button { flow = .project(p) } label: {
                    ProjectImage(project: p).aspectRatio(107.33 / 142.58, contentMode: .fit)
                        .clipShape(.rect(cornerRadius: m.s(16), style: .continuous))
                }
                .buttonStyle(PressStyle()).accessibilityLabel("Open project")
            }
        }
    }

    private var empty: some View {
        VStack(spacing: m.s(4)) {
            Text("It's empty here...").jakarta(15, .bold).foregroundStyle(.white)
            Text("All your images will be saved here").jakarta(13).foregroundStyle(.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, m.s(60))
        .accessibilityIdentifier("empty")
    }

    // MARK: Actions

    private func openGallery() {
        Task {
            if await PhotoLibrary.requestRead() { flow = .gallery } else { dialog = .photosDenied }
        }
    }

    #if DEBUG
    private func applyDebugStart() {
        guard path.isEmpty, flow == nil else { return }
        switch DebugLaunch.start {
        case "projects", "menu", "delete": path = [.projects]
        case "settings": path = [.settings]
        case "paywall": showPaywall = true
        case "source": dialog = .source
        case "photosDenied": dialog = .photosDenied
        case "camera", "cameraDenied": flow = .camera
        case "import", "review", "editor": if let i = DebugLaunch.photo { flow = .debug(i) }
        default: break
        }
    }
    #endif
}

struct ProjectImage: View {
    @Environment(ProjectStore.self) private var store
    let project: Project
    var body: some View {
        Color.surface.overlay {
            if let img = store.thumbnail(project) { Image(uiImage: img).resizable().scaledToFill().allowsHitTesting(false).accessibilityHidden(true) }
        }
        .clipped()
        .contentShape(Rectangle())
    }
}

/// Shown when access was refused earlier; iOS does not ask twice, so Settings is the only way back.
struct PermissionDialog: View {
    enum Kind { case photos, camera }
    let kind: Kind
    let onCancel: () -> Void
    var body: some View {
        DialogCard(icon: kind == .photos ? "ic_warning" : "ic_camera", tint: .lilac,
                   title: kind == .photos ? "No access to photos." : "No access to the camera.",
                   message: kind == .photos
                       ? "Allow photo access in \(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone") Settings to choose a photo and start editing."
                       : "Camera access is used to capture a photo and remove objects from your images.",
                   primary: "Go to Settings",
                   onPrimary: {
                       if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                       onCancel()
                   }, onSecondary: onCancel)
    }
}
