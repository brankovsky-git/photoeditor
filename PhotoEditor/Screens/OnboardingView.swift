import SwiftUI

struct OnboardingView: View {
    @State private var page: Int
    let onFinish: () -> Void

    init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        var first = 0
        #if DEBUG
        first = ["onboarding1": 0, "onboarding2": 1, "onboarding3": 2, "onboardingPaywall": 3][DebugLaunch.start ?? ""] ?? 0
        #endif
        _page = State(initialValue: first)
    }

    private struct Page { let image, kicker, line1, line2, text: String; let focus: UnitPoint }
    private let pages = [
        Page(image: "onb_1", kicker: "THE EVERYDAY EDIT", line1: "Perfect every", line2: "picture",
             text: "A calm, deliberate editing space for the photos you actually want to keep.", focus: UnitPoint(x: 0.5, y: 0.35)),
        Page(image: "onb_2", kicker: "REMOVE THE NOISE", line1: "Focus on", line2: "what matters",
             text: "Clean up distractions, refine skin, and keep the moment exactly as it felt.", focus: UnitPoint(x: 0.5, y: 0.52)),
        Page(image: "onb_3", kicker: "YOUR VISUAL LANGUAGE", line1: "Create your", line2: "own aesthetic",
             text: "Filters, tone, grain, and colour — all tuned by you, never forced on you.", focus: UnitPoint(x: 0.5, y: 0.38)),
    ]

    var body: some View {
        ZStack {
            if page < pages.count {
                let p = pages[page]
                StoryLayout(image: p.image, focus: p.focus, kicker: p.kicker, line1: p.line1, line2: p.line2, dot: page) {
                    Text(p.text)
                } actions: {
                    MainButton(title: "Continue", arrow: true, radius: 16, animated: true, action: next).accessibilityIdentifier("continue")
                }
                .id(page)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
            } else {
                PaywallView(dot: 3, onClose: onFinish).transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    private func next() {
        Haptics.tap()
        withAnimation(.snappy(duration: 0.38)) { page += 1 }
    }
}

/// Photo, headline, dots, button – shared by the onboarding pages and the paywall.
/// Phones and portrait iPads stack them; landscape iPads put the photo on the left.
struct StoryLayout<Copy: View, Actions: View>: View {
    @Environment(\.metrics) private var m
    let image: String
    let focus: UnitPoint
    let kicker, line1, line2: String
    var dot: Int?
    var onClose: (() -> Void)?
    @ViewBuilder let copy: Copy
    @ViewBuilder let actions: Actions

    var body: some View {
        Group {
            if m.isSideBySide {
                HStack(spacing: m.s(44)) {
                    photo.frame(width: m.size.width * 0.5)
                    VStack(alignment: .leading, spacing: m.s(28)) { Spacer(); text(1.25); controls; Spacer() }
                }
                .padding(.vertical, m.s(24))
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    photo.padding(.vertical, m.s(m.isShort ? 10 : 18))
                    text(m.isRegular ? 1.2 : 1)
                    controls.padding(.top, m.s(m.isShort ? 14 : 24))
                }
                .padding(.bottom, m.isShort ? 14 : m.s(12))
            }
        }
        .padding(.horizontal, m.margin)
    }

    private var photo: some View {
        FocalImage(name: image, focus: focus)
            .overlay(LinearGradient(stops: [.init(color: .ink.opacity(0.08), location: 0), .init(color: .clear, location: 0.42), .init(color: .ink.opacity(0.78), location: 1)], startPoint: .top, endPoint: .bottom))
            .clipShape(.rect(cornerRadius: m.s(28), style: .continuous))
            .overlay(alignment: .topLeading) {
                if let onClose {
                    Button(action: onClose) {
                        Icon("ic_close").foregroundStyle(.white).frame(width: max(44, m.s(44)), height: max(44, m.s(44))).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle()).padding(m.s(4)).accessibilityLabel("Close").accessibilityIdentifier("closePaywall")
                }
            }
    }

    private func text(_ k: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: m.s(m.isShort ? 8 : 12)) {
            Text(kicker).mono(9 * k, .medium).tracking(1.44).foregroundStyle(.lime)
            VStack(alignment: .leading, spacing: -m.s(8 * k)) {
                Text(line1).serif(40 * k).foregroundStyle(.cream)
                Text(line2).serif(40 * k, italic: true).foregroundStyle(.lime)
            }
            .tracking(-1.2).lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            copy.jakarta(13 * k).foregroundStyle(.muted).lineSpacing(m.s(3.5))
                .frame(maxWidth: m.s(310 * k), alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: m.s(16)) {
            if let dot {
                HStack(spacing: m.s(6)) {
                    ForEach(0..<5, id: \.self) { i in
                        Capsule().fill(i == dot ? Color.lime : Color.cream.opacity(0.22)).frame(width: m.s(i == dot ? 22 : 6), height: m.s(6))
                    }
                }
                .accessibilityHidden(true)
            }
            actions.frame(maxWidth: m.isSideBySide ? m.s(380) : .infinity)
        }
    }
}

/// Aspect-fill image that keeps a chosen point as close to the centre as possible, whatever the container shape.
struct FocalImage: View {
    let name: String
    var focus: UnitPoint = .center
    var body: some View {
        GeometryReader { geo in
            let img = UIImage(named: name) ?? UIImage()
            let k = max(geo.size.width / max(img.size.width, 1), geo.size.height / max(img.size.height, 1))
            let w = img.size.width * k, h = img.size.height * k
            let x = min(max(geo.size.width / 2 - focus.x * w, geo.size.width - w), 0)
            let y = min(max(geo.size.height / 2 - focus.y * h, geo.size.height - h), 0)
            Image(uiImage: img).resizable().frame(width: w, height: h).offset(x: x, y: y)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .clipped()
        .allowsHitTesting(false)        // clipping hides the overflow but does not stop it from catching taps
        .accessibilityHidden(true)
    }
}
