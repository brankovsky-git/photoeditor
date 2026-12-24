import SwiftUI

struct ProjectsView: View {
    enum Filter: String, CaseIterable { case all = "All", today = "Today", yesterday = "Yesterday" }

    @Environment(\.metrics) private var m
    @Environment(ProjectStore.self) private var store
    @Binding var path: [Route]
    let onOpen: (Project) -> Void
    @State private var filter: Filter = .all
    @State private var menuFor: Project?
    @State private var deleting: Project?
    @State private var export: ExportResult?

    private enum ExportResult { case saved, denied, failed }

    private var items: [Project] {
        let c = Calendar.current
        switch filter {
        case .all: return store.projects
        case .today: return store.projects.filter { c.isDateInToday($0.updatedAt) }
        case .yesterday: return store.projects.filter { c.isDateInYesterday($0.updatedAt) }
        }
    }
    private var columns: Int { m.isRegular ? max(3, Int((m.size.width - 2 * m.margin) / 225)) : 2 }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: m.s(14)) {
                ScreenHeader(title: "Projects", back: { path.removeLast() }) {
                    CircleButton(icon: "ic_gear", label: "Settings") { path.append(.settings) }
                }
                HStack(spacing: m.s(6)) {
                    ForEach(Filter.allCases, id: \.self) { f in Chip(title: f.rawValue, selected: f == filter) { filter = f } }
                }
                .frame(maxWidth: m.isRegular ? m.s(400) : .infinity)
            }
            .padding(.horizontal, m.margin).padding(.bottom, m.s(14))

            if items.isEmpty {
                VStack(spacing: m.s(4)) {
                    Text("It's empty here...").jakarta(15, .bold).foregroundStyle(.white)
                    Text(filter == .all ? "All your images will be saved here" : "No photos edited \(filter.rawValue.lowercased())").jakarta(13).foregroundStyle(.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, m.s(80))
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: m.s(12)), count: columns), spacing: m.s(12)) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, p in card(p, i + 1) }
                    }
                    .padding(.horizontal, m.margin).padding(.bottom, m.s(24))
                }
                .scrollIndicators(.hidden)
            }
        }
        .modalLayer(menuFor != nil, alignment: .bottom, onDismiss: { menuFor = nil }) {
            if let p = menuFor {
                MenuCard(title: "What would you like to do?", items: [
                    MenuItem(title: "Edit photo", icon: "ic_pencil") { menuFor = nil; onOpen(p) },
                    MenuItem(title: "Duplicate", icon: "ic_copy") { menuFor = nil; withAnimation { store.duplicate(p) } },
                    MenuItem(title: "Share", icon: "ic_share") { menuFor = nil; if let url = store.renderURL(p) { SharePresenter.share(photo: url, preview: store.thumbnail(p)) } },
                    MenuItem(title: "Save to Photos", icon: "ic_download") { menuFor = nil; saveToPhotos(p) },
                    MenuItem(title: "Delete", icon: "ic_trash", destructive: true) { menuFor = nil; deleting = p },
                ], onCancel: { menuFor = nil })
            }
        }
        .modalLayer(deleting != nil, onDismiss: { deleting = nil }) {
            DialogCard(icon: "ic_trash", title: "Delete this photo?", message: "Are you sure you want to delete this photo from Projects?",
                       primary: "Delete", primaryKind: .coral,
                       onPrimary: { if let p = deleting { withAnimation { store.delete(p) } }; deleting = nil }, onSecondary: { deleting = nil })
        }
        .alert(export == .saved ? "Saved to Photos" : "Not added to Photos", isPresented: Binding(get: { export != nil }, set: { if !$0 { export = nil } }), presenting: export) { r in
            if r == .denied {
                Button("Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                Button("Cancel", role: .cancel) {}
            } else { Button("OK") {} }
        } message: { r in
            switch r {
            case .saved: Text("The picture is in your photo library.")
            case .denied: Text("The project is safe. Allow access to Photos in Settings and try again.")
            case .failed: Text("The project is safe. Check your storage and try again.")
            }
        }
        #if DEBUG
        .onAppear {
            if DebugLaunch.start == "menu" { menuFor = store.projects.first }
            if DebugLaunch.start == "delete" { deleting = store.projects.first }
        }
        #endif
    }

    /// The way back for a picture that did not get into Photos while it was being saved in the editor.
    private func saveToPhotos(_ p: Project) {
        guard let file = store.renderURL(p) else { export = .failed; return }
        Task {
            do { try await PhotoLibrary.save(file); export = .saved } catch {
                export = (error as? PhotoLibrary.SaveError) == .denied ? .denied : .failed
            }
        }
    }

    private func card(_ p: Project, _ number: Int) -> some View {
        Button { onOpen(p) } label: {
            ProjectImage(project: p).aspectRatio(165 / 183.33, contentMode: .fit)
                .overlay(LinearGradient(stops: [.init(color: .clear, location: 0.52), .init(color: .ink.opacity(0.82), location: 1)], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .bottom) {
                    HStack { Text(day(p.updatedAt)); Spacer(); Text(String(format: "%02d", number)) }
                        .mono(7.5).tracking(0.6).foregroundStyle(.white.opacity(0.72)).padding(m.s(12))
                }
                .clipShape(.rect(cornerRadius: m.s(16), style: .continuous))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Project \(number), \(day(p.updatedAt).lowercased())")
        .overlay(alignment: .topTrailing) {
            Button { menuFor = p } label: {
                Icon("ic_dots", 14).foregroundStyle(.white).frame(width: m.s(30), height: m.s(30))
                    .background(Color.ink.opacity(0.45), in: Circle()).background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.14)))
                    .frame(width: max(44, m.s(44)), height: max(44, m.s(44))).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle()).padding(m.s(3)).accessibilityLabel("More options").accessibilityIdentifier("more_\(number)")
        }
    }

    private func day(_ d: Date) -> String {
        let c = Calendar.current
        if c.isDateInToday(d) { return "TODAY" }
        if c.isDateInYesterday(d) { return "YESTERDAY" }
        return d.formatted(.dateTime.day().month(.abbreviated)).uppercased()
    }
}
