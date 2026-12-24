import SwiftUI

struct EditorView: View {
    @Environment(\.metrics) private var m
    @Environment(ProjectStore.self) private var store
    @Environment(PurchaseManager.self) private var purchases
    @State var model: EditorModel
    @State private var askDiscard = false
    @State private var showPaywall = false
    @State private var showLock = false
    @State private var lockedTool = EditorTool.retouch
    @State private var pickingPhoto = false
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, m.margin).padding(.top, m.s(8))
            if m.isSideBySide { landscape } else { portrait }
        }
        .modalLayer(model.overlay != .none) { statusCard }
        .modalLayer(askDiscard, onDismiss: { askDiscard = false }) {
            DialogCard(icon: "ic_warning", tint: .lilac, title: "Leave without saving?",
                       message: "Your latest changes to this photo will be lost.",
                       primary: "Leave", primaryKind: .coral, secondary: "Keep editing",
                       onPrimary: onClose, onSecondary: { askDiscard = false })
        }
        .modalLayer(showLock, onDismiss: { showLock = false }) {
            DialogCard(icon: "ic_crown", title: "\(lockedTool.title) is a Pro tool",
                       message: "Unlock all Pro tools and use them without limits.",
                       primary: "Unlock Pro", secondary: "Not now",
                       onPrimary: { showLock = false; showPaywall = true }, onSecondary: { showLock = false })
        }
        .background { AppBackground() }
        .sheet(isPresented: $pickingPhoto) { GalleryPicker { useAsBackground($0) }.ignoresSafeArea() }
        .fullScreenCover(isPresented: $showPaywall) { PaywallScreen { showPaywall = false } }
    }

    // MARK: Layouts

    /// iPhone, and iPad in portrait: photo on top, controls below.
    private var portrait: some View {
        VStack(spacing: 0) {
            EditorCanvas(model: model).padding(.top, m.s(10)).padding(.horizontal, m.margin)
            VStack(spacing: 0) {
                EditorPanel(model: model, retry: save, retryExport: retryExport, pickPhoto: { pickingPhoto = true })
                    .padding(.top, m.s(m.isShort ? 4 : 10)).padding(.bottom, m.s(10))
                ToolBar(model: model, axis: .horizontal, locked: lock)
            }
            .frame(maxWidth: m.isRegular ? m.s(520) : .infinity)
            .padding(.horizontal, m.margin)
            .padding(.bottom, m.isRegular ? m.s(16) : (m.isShort ? 10 : 0))
        }
    }

    /// iPad in landscape: photo · controls · vertical tool rail.
    private var landscape: some View {
        HStack(spacing: m.s(14)) {
            EditorCanvas(model: model)
            VStack(spacing: 0) {
                EditorPanel(model: model, retry: save, retryExport: retryExport, pickPhoto: { pickingPhoto = true })
                Spacer(minLength: 0)
            }
            .padding(.horizontal, m.s(16)).padding(.vertical, m.s(8))
            .frame(width: min(m.s(300), m.size.width * 0.34))
            .frame(maxHeight: .infinity)
            .background(Color.surface.opacity(0.6), in: .rect(cornerRadius: m.s(22), style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: m.s(22), style: .continuous).stroke(Color.hairline))
            ToolBar(model: model, axis: .vertical, locked: lock)
        }
        .padding(.horizontal, m.margin).padding(.top, m.s(10)).padding(.bottom, m.s(14))
    }

    private var header: some View {
        HStack(spacing: m.s(8)) {
            CircleButton(icon: "ic_back", label: "Back") { model.hasUnsavedChanges ? (askDiscard = true) : onClose() }
                .accessibilityIdentifier("back")
            Text((model.tool ?? .adjust).header).jakarta(18.72, .bold).foregroundStyle(.cream).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            CircleButton(icon: "ic_undo", label: "Undo", action: model.undo).disabled(!model.canUndo).opacity(model.canUndo ? 1 : 0.5)
            CircleButton(icon: "ic_undo", label: "Redo", mirrored: true, action: model.redo).disabled(!model.canRedo).opacity(model.canRedo ? 1 : 0.5)
            Button(action: save) {
                Text("Save").jakarta(10, .extraBold).foregroundStyle(.ink)
                    .padding(.horizontal, m.s(13)).frame(minWidth: max(44, m.s(51)), minHeight: max(44, m.s(44)))
                    .background(.lime, in: Capsule())
            }
            .buttonStyle(PressStyle()).disabled(!model.canSave).opacity(model.canSave ? 1 : 0.5)
            .accessibilityIdentifier("save")
        }
    }

    @ViewBuilder private var statusCard: some View {
        switch model.overlay {
        case .none: EmptyView()
        case .removing: StatusCard(kind: .progress, text: "Removing...")
        case .saving: StatusCard(kind: .progress, text: "Saving...")
        case .saved: StatusCard(kind: .done, text: "Saved to Gallery!")
        case .savedInProjects: StatusCard(kind: .done, text: "Saved to Projects")
        case .failed: StatusCard(kind: .failed, text: "Photo was not saved.")
        case .notice(let t): StatusCard(kind: .failed, text: t)
        }
    }

    private func save() {
        // Paid tools are locked anyway; this is for a project edited while a subscription was still active.
        guard purchases.isPro || !model.state.usesProTools else { showPaywall = true; return }
        Task { finish(await model.save(to: store)) }
    }

    private func retryExport() {
        Task { finish(await model.retryExport(from: store)) }
    }

    /// A good moment to ask for a rating: a free edit is safely saved.
    private func finish(_ saved: Bool) {
        if saved, model.savedFreeEdit { ReviewPrompt.askOnce() }
    }

    private func lock(_ t: EditorTool) {
        Haptics.tap()
        lockedTool = t
        showLock = true
    }

    private func useAsBackground(_ provider: NSItemProvider?) {
        pickingPhoto = false
        guard let provider else { return }
        Task {
            guard let photo = await PhotoImporter().load(provider),
                  let data = ImageFile.thumbnail(photo, maxPixel: 2000).jpegData(compressionQuality: 0.88) else {
                model.overlay = .notice("This photo could not be opened.")
                try? await Task.sleep(for: .seconds(1.6))
                model.overlay = .none
                return
            }
            model.apply { $0.background = .photo(data) }
        }
    }
}

private struct ToolBar: View {
    @Environment(\.metrics) private var m
    @Environment(PurchaseManager.self) private var purchases
    @Bindable var model: EditorModel
    let axis: Axis
    let locked: (EditorTool) -> Void
    @Namespace private var ns

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: m.s(22), style: .continuous) }

    var body: some View {
        Group {
            if axis == .horizontal {
                ScrollViewReader { scroll in
                    ScrollView(.horizontal) {
                        HStack(spacing: m.s(2)) { ForEach(EditorTool.allCases) { cell($0).id($0) } }.padding(m.s(5))
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    .onChange(of: model.tool, initial: true) { _, t in
                        guard let t else { return }
                        withAnimation(.snappy(duration: 0.28)) { scroll.scrollTo(t, anchor: .center) }
                    }
                }
                .frame(height: m.s(64))
                .clipShape(shape)
                .glassSurface(shape, fill: .surface.opacity(0.86))
            } else {
                VStack(spacing: m.s(2)) { ForEach(EditorTool.allCases) { cell($0) } }
                    .padding(m.s(5))
                    .frame(maxHeight: m.s(500))
                    .glassSurface(shape, fill: .surface.opacity(0.86))
                    .frame(maxHeight: .infinity)
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("toolBar")
    }

    private func cell(_ t: EditorTool) -> some View {
        let on = model.tool == t, paid = t.isPro && !purchases.isPro
        return Button {
            if paid { locked(t) } else { withAnimation(.snappy(duration: 0.28)) { model.tool = t } }
        } label: {
            VStack(spacing: m.s(4)) {
                Icon(t.icon, 18)
                    .overlay(alignment: .topTrailing) { if paid { ProBadge().offset(x: m.s(12), y: -m.s(5)) } }
                Text(t.short).jakarta(8, .bold).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(on ? Color.ink : Color.muted)
            // Five and a half cells on a phone: the cut one shows that the bar scrolls.
            .frame(width: m.s(axis == .vertical ? 62 : m.isRegular ? 54 : 57), height: axis == .horizontal ? m.s(54) : nil)
            .frame(maxHeight: axis == .vertical ? .infinity : nil)
            .background {
                if on { RoundedRectangle(cornerRadius: m.s(13), style: .continuous).fill(.lime).matchedGeometryEffect(id: "tool", in: ns) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("tool_" + t.rawValue)
        .accessibilityValue(paid ? "Pro" : "")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
