import SwiftUI
import CoreText

// Colors come from Assets.xcassets (values taken from the Figma file).
extension Color {
    static let lime = Color("Lime"), ink = Color("Ink"), surface = Color("Surface"), cream = Color("Cream")
    static let muted = Color("Muted"), dim = Color("Dim"), coral = Color("Coral"), lilac = Color("Lilac")
    static let fill = Color("Cream").opacity(0.05)
    static let hairline = Color("Cream").opacity(0.12)
}
extension ShapeStyle where Self == Color {
    static var lime: Color { Color.lime }
    static var ink: Color { Color.ink }
    static var surface: Color { Color.surface }
    static var cream: Color { Color.cream }
    static var muted: Color { Color.muted }
    static var dim: Color { Color.dim }
    static var coral: Color { Color.coral }
    static var lilac: Color { Color.lilac }
    static var hairline: Color { Color.hairline }
}

/// Window-derived sizing. The Figma frame is 390 pt wide; everything scales from it.
struct UIMetrics: Equatable {
    var size = CGSize(width: 390, height: 844)

    /// iPad-class layout. In a narrow Split View / Slide Over the iPad falls back to the phone layout.
    var isRegular: Bool { size.width >= 600 }
    /// iPad in landscape: content and controls sit side by side.
    var isSideBySide: Bool { isRegular && size.width > size.height }

    var scale: CGFloat {
        if isRegular { return min(size.width, size.height) >= 960 ? 1.4 : 1.26 }
        return min(max(size.width / 390, 0.9), 1.12)
    }
    func s(_ v: CGFloat) -> CGFloat { (v * scale * 2).rounded() / 2 }

    var margin: CGFloat { isRegular ? max(40, size.width * 0.05) : s(24) }
    /// Short phones (SE): vertical rhythm gets tighter so nothing needs scrolling.
    var isShort: Bool { !isRegular && size.height < 700 }
}

private struct MetricsKey: EnvironmentKey { static let defaultValue = UIMetrics() }
extension EnvironmentValues {
    var metrics: UIMetrics {
        get { self[MetricsKey.self] }
        set { self[MetricsKey.self] = newValue }
    }
}

enum FontLoader {
    static func registerBundledFonts() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }
}

enum Jakarta: String { case regular = "Regular", medium = "Medium", semiBold = "SemiBold", bold = "Bold", extraBold = "ExtraBold" }
enum Mono: String { case regular = "Regular", medium = "Medium", semiBold = "SemiBold" }

enum AppFont {
    static func jakarta(_ size: CGFloat, _ w: Jakarta) -> Font { .custom("PlusJakartaSans-\(w.rawValue)", size: size) }
    static func mono(_ size: CGFloat, _ w: Mono) -> Font { .custom("IBMPlexMono-\(w.rawValue)", size: size) }
    static func serif(_ size: CGFloat, italic: Bool) -> Font { .custom("InstrumentSerif-\(italic ? "Italic" : "Regular")", size: size) }
}

private struct ScaledFont: ViewModifier {
    @Environment(\.metrics) private var m
    let make: (CGFloat) -> Font
    let size: CGFloat
    func body(content: Content) -> some View { content.font(make(max(9, m.s(size)))) }
}
extension View {
    func jakarta(_ size: CGFloat, _ w: Jakarta = .regular) -> some View { modifier(ScaledFont(make: { AppFont.jakarta($0, w) }, size: size)) }
    func mono(_ size: CGFloat, _ w: Mono = .regular) -> some View { modifier(ScaledFont(make: { AppFont.mono($0, w) }, size: size)) }
    func serif(_ size: CGFloat, italic: Bool = false) -> some View { modifier(ScaledFont(make: { AppFont.serif($0, italic: italic) }, size: size)) }

    /// Liquid Glass on iOS 26, a plain translucent fill before it.
    @ViewBuilder func glassSurface<S: Shape>(_ shape: S, fill: Color = .fill, stroke: Color = .hairline) -> some View {
        if #available(iOS 26, *) {
            self.background(fill, in: shape).glassEffect(.regular.tint(Color.ink.opacity(0.55)), in: shape)
                .overlay(shape.stroke(stroke, lineWidth: 1))
        } else {
            self.background(fill, in: shape).background(.ultraThinMaterial.opacity(0.35), in: shape)
                .overlay(shape.stroke(stroke, lineWidth: 1))
        }
    }
}

/// Ink base, lilac glow top-right, coral glow bottom-left, 5 % grain – as in every Figma frame.
struct AppBackground: View {
    var body: some View {
        GeometryReader { geo in
            let r = max(geo.size.width, geo.size.height)
            ZStack {
                Color.ink
                RadialGradient(colors: [.lilac.opacity(0.12), .lilac.opacity(0)], center: UnitPoint(x: 0.82, y: -0.08), startRadius: 0, endRadius: r * 0.42)
                RadialGradient(colors: [.coral.opacity(0.07), .coral.opacity(0)], center: UnitPoint(x: 0.08, y: 1.08), startRadius: 0, endRadius: r * 0.38)
                Image("grain").resizable(resizingMode: .tile).opacity(0.05).blendMode(.softLight)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
