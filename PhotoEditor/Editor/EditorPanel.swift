import SwiftUI

/// Controls under (or, on a landscape iPad, next to) the photo.
struct EditorPanel: View {
    @Environment(\.metrics) private var m
    @Bindable var model: EditorModel
    let retry: () -> Void
    let retryExport: () -> Void
    let pickPhoto: () -> Void

    private var columns: Int { 3 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.needsRetry { retryPanel } else if let issue = model.exportIssue { exportPanel(issue) } else {
                switch model.tool {
                case nil: chooseTool
                case .adjust: adjust
                case .filters: filters
                case .retouch: retouch
                case .crop: crop
                case .remove: remove
                case .frame: framePanel
                case .background: backgroundPanel
                case .light: lightPanel
                case .vhs: vhsPanel
                }
            }
        }
        .transaction { $0.animation = nil }
    }

    private func title(_ t: String, badge: (text: String, warning: Bool)?) -> some View {
        HStack {
            Text(t).jakarta(18.72, .bold).foregroundStyle(.cream).lineLimit(1).minimumScaleFactor(0.8)
            Spacer()
            if let badge { Badge(text: badge.text, color: badge.warning ? .coral : .lime).accessibilityIdentifier("badge") }
        }
        .frame(height: m.s(m.isShort ? 40 : 54))
    }

    private func grid<T: Identifiable & Hashable>(_ items: [T], _ columns: Int, title: @escaping (T) -> String, selected: @escaping (T) -> Bool, tap: @escaping (T) -> Void) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: m.s(6)), count: columns), spacing: m.s(6)) {
            ForEach(items, id: \.self) { i in Chip(title: title(i), selected: selected(i)) { tap(i) } }
        }
    }

    // MARK: Panels

    private var chooseTool: some View {
        VStack(spacing: m.s(6)) {
            Icon("ic_choose", 24).foregroundStyle(.lime).padding(.bottom, m.s(4))
            Text("Choose a tool to start editing").jakarta(15, .medium).foregroundStyle(.white)
            Text(m.isSideBySide ? "All tools are on the right" : "Swipe the bar below to see all tools").jakarta(12).foregroundStyle(Color(red: 0.557, green: 0.557, blue: 0.576))
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity).padding(.vertical, m.s(22)).padding(.horizontal, m.s(10))
        .background(Color.fill, in: .rect(cornerRadius: m.s(24), style: .continuous))
        .padding(.top, m.s(14)).padding(.bottom, m.s(m.isShort ? 10 : 34))
    }

    private var adjust: some View {
        Group {
            title("Adjust", badge: model.badge)
            LimeSlider(title: model.adjustKind.title,
                       value: Binding(get: { model.state[model.adjustKind] }, set: { v in model.update { $0[model.adjustKind] = v } }),
                       range: -100...100) { if !$0 { model.commit() } }
            grid(AdjustKind.allCases, columns, title: \.title, selected: { $0 == model.adjustKind }) { model.adjustKind = $0 }
                .padding(.top, m.s(8))
        }
    }

    private var retouch: some View {
        let off = model.faceStatus == .missing
        return Group {
            title("Retouch", badge: model.badge)
            Group {
                LimeSlider(title: model.retouchKind.title,
                           value: Binding(get: { model.state[model.retouchKind] }, set: { v in model.update { $0[model.retouchKind] = v } }),
                           range: 0...100) { if !$0 { model.commit() } }
                grid(RetouchKind.allCases, 4, title: \.title, selected: { $0 == model.retouchKind }) { model.retouchKind = $0 }
                    .padding(.top, m.s(8)).opacity(off ? 0.5 : 1)
                if model.retouchKind == .tan {
                    grid(TanShade.allCases, 3, title: \.title, selected: { $0 == model.state.tanShade ?? .medium }) { k in model.apply { $0.tanShade = k } }
                        .padding(.top, m.s(8))
                }
            }
            .disabled(off)
        }
    }

    private var filters: some View {
        Group {
            title("Filters", badge: model.badge)
            LimeSlider(title: "Intensity",
                       value: Binding(get: { model.state.filterIntensity }, set: { v in model.update { $0.filterIntensity = v } }),
                       range: 0...100) { if !$0 { model.commit() } }
            HStack(spacing: m.s(6)) { ForEach(FilterKind.allCases) { filterCell($0) } }.padding(.top, m.s(10))
        }
    }

    private func filterCell(_ k: FilterKind) -> some View {
        let on = model.state.filter == k, shape = RoundedRectangle(cornerRadius: m.s(13), style: .continuous)
        return Button { model.apply { $0.filter = k; $0.filterIntensity = 100 } } label: {
            Color.surface
                .overlay { if let t = model.filterThumbs[k] { Image(uiImage: t).resizable().scaledToFill().allowsHitTesting(false) } }
                .overlay(LinearGradient(stops: [.init(color: .clear, location: 0.38), .init(color: .ink.opacity(0.2), location: 0.58), .init(color: .ink.opacity(0.82), location: 1)], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .bottom) {
                    Text(k.title).jakarta(9, .bold).foregroundStyle(on ? Color.lime : .white.opacity(0.94))
                        .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 3).padding(.bottom, m.s(9))
                }
                .overlay(alignment: .topTrailing) {
                    if on { Icon("ic_check", 10).foregroundStyle(.ink).frame(width: m.s(18), height: m.s(18)).background(.lime, in: Circle()).padding(m.s(6)) }
                }
                .frame(height: m.s(m.isSideBySide ? 62 : 68))
                .clipShape(shape).contentShape(shape)
                .overlay(shape.strokeBorder(on ? Color.lime : Color.cream.opacity(0.09), lineWidth: on ? 2 : 1))
                .shadow(color: .lime.opacity(on ? 0.16 : 0), radius: 12, y: 8)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(k.title).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var crop: some View {
        Group {
            title("Crop & rotate", badge: nil)
            HStack(spacing: m.s(6)) {
                action("Rotate L", "ic_rotate_l") { $0.rotateLeft() }
                action("Rotate R", "ic_rotate_r") { $0.rotateRight() }
                action("Flip H", "ic_flip_h") { $0.flipHorizontal() }
                action("Flip V", "ic_flip_v") { $0.flipVertical() }
            }
            grid(CropRatio.allCases, 4, title: \.rawValue, selected: { $0 == model.state.geometry.ratio }) { r in
                let size = model.sourceSize
                model.apply { $0.geometry.apply(r, imageSize: size) }
            }
            .padding(.top, m.s(10))
        }
    }

    private func action(_ t: String, _ icon: String, _ f: @escaping (inout Geometry) -> Void) -> some View {
        Button { model.apply { f(&$0.geometry) } } label: {
            VStack(spacing: m.s(3)) {
                Icon(icon, 16)
                Text(t).jakarta(7.5, .semiBold).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(.cream)
            .frame(maxWidth: .infinity, minHeight: max(44, m.s(44)))
            .background(Color.cream.opacity(0.04), in: .rect(cornerRadius: m.s(11), style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: m.s(11), style: .continuous).stroke(Color.hairline))
        }
        .buttonStyle(PressStyle())
    }

    private var remove: some View {
        Group {
            title("Remove", badge: model.badge)
            grid(RemoveMode.allCases, 3, title: \.title, selected: { $0 == model.removeMode }) { model.removeMode = $0 }
            if model.removeMode == .brush {
                LimeSlider(title: "Brush size", showsValue: true, value: $model.brushSize, range: 5...100).padding(.top, m.s(10))
            }
            HStack(spacing: m.s(6)) {
                Circle().fill(.lime).frame(width: m.s(5), height: m.s(5))
                Text(hint).mono(8).tracking(0.32).foregroundStyle(.muted).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.top, m.s(12))
            MainButton(title: "Remove", action: model.removeSelection).disabled(!model.canRemove).padding(.top, m.s(8))
                .accessibilityIdentifier("removeButton")
        }
    }

    private var hint: String {
        switch model.removeMode {
        case .brush: return "Paint over an object"
        case .background: return "Keeps the main subject, clears the rest"
        case .people:
            if !model.peopleLoaded { return "Looking for people..." }
            if model.people.isEmpty { return "No people found. Try Brush" }
            let n = model.selectedPeople.count
            return n == 0 ? "Tap a person to select" : n == 1 ? "1 person selected" : "\(n) people selected"
        }
    }

    // MARK: Paid tools

    private func note(_ t: String) -> some View {
        Text(t).jakarta(11).foregroundStyle(.muted).multilineTextAlignment(.center).lineLimit(2).frame(maxWidth: .infinity)
    }

    private var backgroundPanel: some View {
        let fill = model.state.background
        return Group {
            title("Background", badge: model.badge)
            Group {
                HStack(spacing: m.s(6)) {
                    Chip(title: "Original", selected: fill == nil) { model.apply { $0.background = nil } }
                    Chip(title: "Color", selected: fill?.title == "Color") { model.apply { $0.background = .color(BackgroundFill.swatches[0]) } }
                    Chip(title: "Gradient", selected: fill?.title == "Gradient") { model.apply { $0.background = .gradient(.sunset) } }
                    Chip(title: "Photo", selected: fill?.title == "Photo", action: pickPhoto)
                    Chip(title: "Clear", selected: fill == .clear) { model.apply { $0.background = .clear } }
                }
                Group {
                    switch fill {
                    case .color(let hex): colors(hex)
                    case .gradient(let g): gradients(g)
                    case .photo: MainButton(title: "Choose another photo", kind: .ghost, radius: 12, height: 42, fontSize: 11, action: pickPhoto)
                    case .clear: note("The background is transparent. The photo is saved as PNG.")
                    case nil: note(model.subjectStatus == .searching ? "Looking for the subject..." : "The person or object stays, everything behind it changes")
                    }
                }
                .frame(minHeight: m.s(66)).padding(.top, m.s(8))
            }
            .disabled(model.subjectStatus == .missing).opacity(model.subjectStatus == .missing ? 0.5 : 1)
        }
    }

    private func colors(_ hex: String) -> some View {
        HStack(spacing: 0) {
            ForEach(BackgroundFill.swatches, id: \.self) { c in
                Button { model.apply { $0.background = .color(c) } } label: {
                    Circle().fill(Color(hex: c)).overlay(Circle().stroke(Color.hairline))
                        .padding(m.s(4)).overlay(Circle().strokeBorder(c == hex ? Color.lime : .clear, lineWidth: 2))
                        .frame(width: m.s(38), height: m.s(38)).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle()).accessibilityLabel("Color \(c)").accessibilityAddTraits(c == hex ? .isSelected : [])
            }
            ColorPicker("Custom color", selection: Binding(get: { Color(hex: hex) }, set: { model.pickColor($0.hex) }), supportsOpacity: false)
                .labelsHidden().frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private func gradients(_ selected: BackgroundFill.Gradient) -> some View {
        HStack(spacing: m.s(8)) {
            ForEach(BackgroundFill.Gradient.allCases) { g in
                let on = g == selected, shape = RoundedRectangle(cornerRadius: m.s(13), style: .continuous)
                Button { model.apply { $0.background = .gradient(g) } } label: {
                    VStack(spacing: m.s(4)) {
                        shape.fill(LinearGradient(colors: [Color(hex: g.colors.0), Color(hex: g.colors.1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay(shape.strokeBorder(on ? Color.lime : Color.hairline, lineWidth: on ? 2 : 1)).frame(height: m.s(44))
                        Text(g.title).jakarta(9, .bold).foregroundStyle(on ? Color.cream : Color.muted).lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle()).accessibilityLabel(g.title).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private var lightPanel: some View {
        let on = model.state.light != nil
        return Group {
            title("Studio Light", badge: model.badge)
            grid(Choice.list(StudioLight.Preset.allCases), columns, title: { $0.value?.title ?? "None" },
                 selected: { $0.value == model.state.light?.preset }) { c in
                model.apply { s in
                    guard let p = c.value else { s.light = nil; return }
                    if s.light == nil { s.light = StudioLight() }
                    s.light?.preset = p
                }
            }
            Group {
                LimeSlider(title: "Intensity", showsValue: true,
                           value: Binding(get: { model.state.light?.intensity ?? 0 }, set: { v in model.update { $0.light?.intensity = v } }),
                           range: 0...100) { if !$0 { model.commit() } }
                LimeSlider(title: "Softness", showsValue: true,
                           value: Binding(get: { model.state.light?.softness ?? 0 }, set: { v in model.update { $0.light?.softness = v } }),
                           range: 0...100) { if !$0 { model.commit() } }
            }
            .padding(.top, m.s(6)).disabled(!on)
        }
    }

    private var vhsPanel: some View {
        let on = model.state.vhs != nil
        return Group {
            title("VHS", badge: model.badge)
            grid(Choice.list(VHSEffect.Kind.allCases), 4, title: { $0.value?.title ?? "None" },
                 selected: { $0.value == model.state.vhs?.kind }) { c in
                model.apply { s in
                    guard let k = c.value else { s.vhs = nil; return }
                    if s.vhs == nil { s.vhs = VHSEffect() }
                    s.vhs?.kind = k
                }
            }
            Group {
                LimeSlider(title: "Distortion", showsValue: true,
                           value: Binding(get: { model.state.vhs?.distortion ?? 0 }, set: { v in model.update { $0.vhs?.distortion = v } }),
                           range: 0...100) { if !$0 { model.commit() } }
                LimeSlider(title: "Noise", showsValue: true,
                           value: Binding(get: { model.state.vhs?.noise ?? 0 }, set: { v in model.update { $0.vhs?.noise = v } }),
                           range: 0...100) { if !$0 { model.commit() } }
                Toggle(isOn: Binding(get: { model.state.vhs?.stamp ?? false }, set: { v in model.apply { $0.vhs?.stamp = v } })) {
                    Text("Date stamp").jakarta(10.5, .semiBold).foregroundStyle(.cream)
                }
                .tint(.lime).frame(minHeight: m.s(38)).opacity(on ? 1 : 0.5).accessibilityIdentifier("stamp")
            }
            .padding(.top, m.s(6)).disabled(!on)
        }
    }

    /// A list entry that may also be "None".
    private struct Choice<V: Hashable>: Hashable, Identifiable {
        let value: V?
        var id: Self { self }
        static func list(_ all: [V]) -> [Choice<V>] { [Choice(value: nil)] + all.map { Choice(value: $0) } }
    }

    private var framePanel: some View {
        Group {
            title("Frame", badge: model.badge)
            LimeSlider(title: "Width",
                       value: Binding(get: { model.state.frameWidth }, set: { v in model.update { $0.frameWidth = v } }),
                       range: 0...100) { if !$0 { model.commit() } }
                .disabled(model.state.frame == .none)
            grid(FrameKind.allCases, columns, title: \.title, selected: { $0 == model.state.frame }) { k in model.apply { $0.frame = k } }
                .padding(.top, m.s(8))
        }
    }

    /// The project is safe; only the copy in Photos is missing.
    private func exportPanel(_ issue: EditorModel.ExportIssue) -> some View {
        Group {
            title("Not added to Photos", badge: ("PROJECT SAVED", false))
            Text(issue == .denied ? "Your edit is saved in Projects. To add it to Photos, allow access in Settings and try again."
                                  : "Your edit is saved in Projects, but it could not be added to Photos. Check your storage and try again.")
                .jakarta(11.5).foregroundStyle(.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: m.s(8)) {
                MainButton(title: "Try again", radius: 12, height: 42, fontSize: 11, action: retryExport).accessibilityIdentifier("retryExport")
                if issue == .denied {
                    MainButton(title: "Settings", kind: .ghost, radius: 12, height: 42, fontSize: 11) {
                        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                    }
                }
                MainButton(title: "Back", kind: .ghost, radius: 12, height: 42, fontSize: 11) { model.exportIssue = nil }
                    .accessibilityIdentifier("closeExport")
            }
            .padding(.top, m.s(10))
        }
    }

    private var retryPanel: some View {
        Group {
            title("Photo was not saved", badge: ("RETRY", true))
            Text("The edit is still here. Check your storage and try saving again.").jakarta(11.5).foregroundStyle(.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: m.s(8)) {
                MainButton(title: "Try again", radius: 12, height: 42, fontSize: 11, action: retry)
                MainButton(title: "Back", kind: .ghost, radius: 12, height: 42, fontSize: 11) { model.needsRetry = false }
            }
            .padding(.top, m.s(10))
        }
    }
}

extension Color {
    /// "RRGGBB"
    init(hex: String) {
        let c = BackgroundFill.rgb(hex)
        self.init(.sRGB, red: c.0, green: c.1, blue: c.2)
    }
    var hex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: nil)
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}
