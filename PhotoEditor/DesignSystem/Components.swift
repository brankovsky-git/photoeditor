import SwiftUI

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Icon from the Figma file, tinted by the current foreground style.
struct Icon: View {
    @Environment(\.metrics) private var m
    let name: String
    var size: CGFloat = 19
    init(_ name: String, _ size: CGFloat = 19) { self.name = name; self.size = size }
    var body: some View {
        Image(name).resizable().scaledToFit().frame(width: m.s(size), height: m.s(size)).accessibilityHidden(true)
    }
}

struct CircleButton: View {
    @Environment(\.metrics) private var m
    let icon: String
    let label: String
    var filled = false
    var mirrored = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(icon)
                .scaleEffect(x: mirrored ? -1 : 1)
                .foregroundStyle(filled ? Color.ink : Color.cream)
                .frame(width: max(44, m.s(44)), height: max(44, m.s(44)))
                .modifier(CircleSurface(filled: filled))
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
    private struct CircleSurface: ViewModifier {
        let filled: Bool
        func body(content: Content) -> some View {
            if filled { content.background(.lime, in: Circle()) } else { content.glassSurface(Circle()) }
        }
    }
}

struct MainButton: View {
    enum Kind { case lime, coral, ghost }
    @Environment(\.metrics) private var m
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    var kind: Kind = .lime
    var arrow = false
    var radius: CGFloat = 24
    var height: CGFloat = 52
    var fontSize: CGFloat = 13
    var busy = false
    /// Breathing glow, a sweep of light and a nudging arrow. For the one main action of onboarding and paywall.
    var animated = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if animated, enabled, !busy, !reduceMotion {
                TimelineView(.animation) { t in
                    label(Motion(time: t.date.timeIntervalSinceReferenceDate))
                }
            } else {
                label(Motion())
            }
        }
        .buttonStyle(PressStyle())
        .opacity(enabled ? 1 : 0.5)
    }

    /// Button look at one moment of the 3-second loop; the default value is the resting state.
    private struct Motion {
        var pulse: CGFloat = 0          // 0…1, twice per loop
        var nudge: CGFloat = 0          // 0…1, arrow
        var sweep: CGFloat?             // 0…1 while the light crosses the button
        init() {}
        init(time: TimeInterval) {
            let t = time.truncatingRemainder(dividingBy: 3)
            pulse = 0.5 - 0.5 * cos(t / 1.5 * 2 * .pi)
            nudge = max(0, sin(t / 1.5 * 2 * .pi))
            sweep = t < 0.95 ? t / 0.95 : nil
        }
    }

    private func label(_ motion: Motion) -> some View {
        let shape = RoundedRectangle(cornerRadius: m.s(radius), style: .continuous)
        return HStack(spacing: m.s(9)) {
                if busy { ProgressView().tint(.ink) } else {
                    Text(title).jakarta(fontSize, .extraBold).tracking(-0.13).lineLimit(1).minimumScaleFactor(0.8)
                    if arrow { Icon("ic_arrow_right", 18).offset(x: m.s(5) * motion.nudge) }
                }
            }
            .foregroundStyle(kind == .ghost ? Color.cream : Color.ink)
            .padding(.horizontal, m.s(14))
            .frame(maxWidth: .infinity, minHeight: m.s(height))
            .background {
                shape.fill(background)
                    .overlay {
                        if let sweep = motion.sweep {
                            GeometryReader { geo in
                                let w = geo.size.width * 0.32
                                LinearGradient(colors: [.white.opacity(0), .white.opacity(0.6), .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: w, height: geo.size.height * 2.4)
                                    .rotationEffect(.degrees(18))
                                    .position(x: -w + (geo.size.width + 2 * w) * sweep, y: geo.size.height / 2)
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    .clipShape(shape)
                    .shadow(color: background.opacity(0.45 * motion.pulse), radius: m.s(14))
            }
            .overlay { if kind == .ghost { shape.stroke(Color.hairline) } }
            .contentShape(.rect)
            .scaleEffect(1 + 0.018 * motion.pulse)
    }
    private var background: Color {
        switch kind { case .lime: .lime; case .coral: .coral; case .ghost: .fill }
    }
}

/// Capsule option used for tools, ratios and project filters.
/// Crown on everything that needs a subscription.
struct ProBadge: View {
    @Environment(\.metrics) private var m
    var body: some View {
        Icon("ic_crown", 9).foregroundStyle(.ink)
            .frame(width: m.s(15), height: m.s(15)).background(.lime, in: Circle())
    }
}

struct Chip: View {
    @Environment(\.metrics) private var m
    let title: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).jakarta(10, .bold).lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(selected ? Color.ink : Color.muted)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: m.s(36))
                .background(selected ? Color.lime : Color.fill, in: Capsule())
                .overlay(Capsule().stroke(selected ? Color.clear : Color.hairline))
                .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Small mono badge: "+25", "BRUSH", "NO FACE FOUND".
struct Badge: View {
    @Environment(\.metrics) private var m
    let text: String
    var color: Color = .lime
    var body: some View {
        Text(text).mono(9).foregroundStyle(color).lineLimit(1)
            .contentTransition(.numericText())
            .padding(.horizontal, m.s(8))
            .frame(minWidth: m.s(42), minHeight: m.s(26))
            .background(color.opacity(0.11), in: Capsule())
    }
}

struct LimeSlider: View {
    @Environment(\.metrics) private var m
    @Environment(\.isEnabled) private var enabled
    let title: String
    var showsValue = false
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// Called once at the start and once at the end of a drag.
    var onEditing: (Bool) -> Void = { _ in }
    @State private var dragging = false

    private var fraction: CGFloat { CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound)) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).jakarta(10.5, .semiBold).foregroundStyle(.cream)
                Spacer()
                if showsValue { Text("\(Int(value.rounded()))").mono(9, .semiBold).foregroundStyle(.muted) }
            }
            GeometryReader { geo in
                let thumb = m.s(24), travel = geo.size.width - thumb
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.cream.opacity(0.14)).frame(height: m.s(4))
                    Capsule().fill(.lime).frame(width: thumb / 2 + travel * fraction, height: m.s(4))
                    Circle().fill(.white).frame(width: thumb, height: thumb)
                        .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                        .offset(x: travel * fraction)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if !dragging { dragging = true; onEditing(true) }
                        let f = min(max((g.location.x - thumb / 2) / max(travel, 1), 0), 1)
                        var v = (range.lowerBound + Double(f) * (range.upperBound - range.lowerBound)).rounded()
                        if range.lowerBound < 0, abs(v) <= 2 { v = 0 }      // snap to neutral
                        if v == 0, value != 0, range.lowerBound < 0 { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                        value = v
                    }
                    .onEnded { _ in dragging = false; onEditing(false) })
            }
            .frame(height: m.s(30))
        }
        .opacity(enabled ? 1 : 0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(Int(value.rounded()))")
        .accessibilityAdjustableAction { dir in
            onEditing(true)
            value = min(max(value + (dir == .increment ? 5 : -5), range.lowerBound), range.upperBound)
            onEditing(false)
        }
    }
}

/// Back button · centred title · optional trailing control.
struct ScreenHeader<Trailing: View>: View {
    @Environment(\.metrics) private var m
    let title: String
    let back: () -> Void
    @ViewBuilder var trailing: Trailing
    var body: some View {
        ZStack {
            Text(title).jakarta(20, .extraBold).foregroundStyle(.cream).accessibilityAddTraits(.isHeader)
            HStack {
                CircleButton(icon: "ic_back", label: "Back", action: back).accessibilityIdentifier("back")
                Spacer()
                trailing
            }
        }
        .padding(.top, m.s(8))
    }
}

/// The Figma frames blur the whole screen behind dialogs instead of using a system sheet.
struct ModalLayer<Card: View>: ViewModifier {
    let isPresented: Bool
    var alignment: Alignment = .center
    var onDismiss: (() -> Void)?
    @ViewBuilder var card: Card
    @Environment(\.metrics) private var m

    func body(content: Content) -> some View {
        content
            .blur(radius: isPresented ? 14 : 0)
            .overlay {
                ZStack(alignment: m.isRegular ? .center : alignment) {
                    Color.ink.opacity(0.66).ignoresSafeArea().onTapGesture { onDismiss?() }
                    if isPresented { card.transition(.identity) }
                }
                .opacity(isPresented ? 1 : 0)
                .allowsHitTesting(isPresented)
                .accessibilityAddTraits(isPresented ? .isModal : [])
                .accessibilityHidden(!isPresented)
            }
            .animation(.easeInOut(duration: 0.22), value: isPresented)
    }
}
extension View {
    func modalLayer<Card: View>(_ isPresented: Bool, alignment: Alignment = .center, onDismiss: (() -> Void)? = nil,
                                @ViewBuilder card: () -> Card) -> some View {
        modifier(ModalLayer(isPresented: isPresented, alignment: alignment, onDismiss: onDismiss, card: card))
    }
    func cardSurface(radius: CGFloat) -> some View {
        background(.surface, in: .rect(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.cream.opacity(0.2)))
            .shadow(color: .black.opacity(0.32), radius: 25, y: 18)
    }
}

struct DialogCard: View {
    @Environment(\.metrics) private var m
    let icon: String
    var tint: Color = .lime
    let title: String
    let message: String
    let primary: String
    var primaryKind: MainButton.Kind = .lime
    var secondary = "Cancel"
    let onPrimary: () -> Void
    let onSecondary: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Icon(icon, 26).foregroundStyle(tint)
                .frame(width: m.s(52), height: m.s(52))
                .background(tint.opacity(0.12), in: .rect(cornerRadius: m.s(16), style: .continuous))
            Text(title).jakarta(20, .extraBold).foregroundStyle(.cream).padding(.top, m.s(16))
            Text(message).jakarta(12).foregroundStyle(.muted).lineSpacing(m.s(3)).padding(.top, m.s(10)).padding(.horizontal, m.s(12))
            VStack(spacing: m.s(8)) {
                MainButton(title: primary, kind: primaryKind, action: onPrimary).accessibilityIdentifier("dialogPrimary")
                MainButton(title: secondary, kind: .ghost, action: onSecondary).accessibilityIdentifier("dialogSecondary")
            }
            .padding(.top, m.s(22))
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(m.s(24))
        .frame(maxWidth: m.s(342))
        .cardSurface(radius: m.s(28))
        .padding(.horizontal, m.isRegular ? 0 : m.s(24))
    }
}

struct MenuItem: Identifiable {
    let id = UUID()
    let title: String, icon: String
    var destructive = false
    let action: () -> Void
}

/// "What would you like to do?" card.
struct MenuCard: View {
    @Environment(\.metrics) private var m
    let title: String
    let items: [MenuItem]
    let onCancel: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule().fill(Color.cream.opacity(0.22)).frame(width: m.s(48), height: m.s(4))
                .frame(maxWidth: .infinity).padding(.top, 2).opacity(m.isRegular ? 0 : 1)
            Text(title).jakarta(16, .bold).foregroundStyle(.cream)
                .padding(.horizontal, m.s(10)).padding(.top, m.s(14)).padding(.bottom, m.s(20))
            ForEach(items) { item in
                Button(action: item.action) {
                    HStack(spacing: m.s(12)) {
                        Icon(item.icon, 18).foregroundStyle(item.destructive ? Color.coral : Color.muted)
                        Text(item.title).jakarta(12, .semiBold).foregroundStyle(item.destructive ? Color.coral : Color.cream)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, m.s(10)).frame(minHeight: m.s(52)).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
            MainButton(title: "Cancel", kind: .ghost, action: onCancel).padding(.top, m.s(6))
        }
        .padding(m.s(10))
        .frame(maxWidth: m.isRegular ? m.s(366) : .infinity)
        .cardSurface(radius: m.s(28))
        .padding(.horizontal, m.isRegular ? 0 : m.s(12))
        .padding(.bottom, m.isShort ? 12 : 0)
    }
}

/// Black pill card: "Removing…", "Saved to Gallery!", "Photo was not saved."
struct StatusCard: View {
    enum Kind { case progress, done, failed }
    @Environment(\.metrics) private var m
    let kind: Kind
    let text: String
    var body: some View {
        VStack(spacing: m.s(12)) {
            switch kind {
            case .progress: DotsLoader()
            case .done: Badge(text: "DONE", color: Color(red: 0.42, green: 0.86, blue: 0.66))
            case .failed: Badge(text: "Ooops!", color: .coral)
            }
            Text(text).jakarta(16, .semiBold).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, m.s(20)).padding(.vertical, m.s(24))
        .frame(width: m.s(250))
        .background(.black, in: .rect(cornerRadius: m.s(24), style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("status")
    }
}

struct DotsLoader: View {
    @Environment(\.metrics) private var m
    var body: some View {
        TimelineView(.animation) { t in
            let a = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2 * 360
            ZStack {
                ForEach(0..<5, id: \.self) { i in
                    Circle().fill(.lime).frame(width: m.s(8.5), height: m.s(8.5)).offset(y: -m.s(12)).rotationEffect(.degrees(Double(i) * 72))
                }
            }
            .rotationEffect(.degrees(a))
        }
        .frame(width: m.s(34), height: m.s(33))
    }
}

/// Keeps the edge-swipe "back" gesture although the navigation bar is replaced by our own header.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }
    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { viewControllers.count > 1 }
}
