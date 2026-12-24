import SwiftUI

/// Rounded photo card. The whole picture is always visible; a blurred copy fills the rest of the card.
struct EditorCanvas: View {
    @Environment(\.metrics) private var m
    let model: EditorModel

    var body: some View {
        GeometryReader { geo in
            let rect = fit(model.canvasSize, in: geo.size)
            ZStack {
                Color.surface
                if let img = model.preview {
                    if model.state.background != .clear {       // nothing useful to blur in a transparent picture
                        Image(uiImage: img).resizable().scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height).clipped()
                            .blur(radius: 30, opaque: true).overlay(Color.ink.opacity(0.45)).allowsHitTesting(false).accessibilityHidden(true)
                    }
                    if model.state.background == .clear { Checkerboard().frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY) }
                    Image(uiImage: img).resizable()
                        .frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY).allowsHitTesting(false)
                        .accessibilityLabel("Photo being edited")
                }
                if !(model.tool == .crop || model.tool == .remove) {
                    LinearGradient(stops: [.init(color: .ink.opacity(0.16), location: 0), .init(color: .clear, location: 0.3),
                                           .init(color: .clear, location: 0.7), .init(color: .ink.opacity(0.38), location: 1)],
                                   startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
                }
                if !model.needsRetry { toolOverlay(rect) }
            }
            .overlay(alignment: .topLeading) {
                if let tag = model.photoTag { PhotoTag(text: tag).padding(m.s(12)).allowsHitTesting(false) }
            }
        }
        .clipShape(.rect(cornerRadius: m.s(22), style: .continuous))
    }

    @ViewBuilder private func toolOverlay(_ rect: CGRect) -> some View {
        switch model.tool {
        case .crop: CropOverlay(model: model, area: rect)
        case .remove where model.removeMode == .people: PeopleOverlay(model: model, area: rect)
        case .remove where model.removeMode == .brush: BrushOverlay(model: model, area: rect)
        case .light: if model.state.light != nil { LightOverlay(model: model, area: rect) }
        default: EmptyView()
        }
    }

    private func fit(_ s: CGSize, in box: CGSize) -> CGRect {
        guard s.width > 0, s.height > 0, box.width > 0, box.height > 0 else { return CGRect(origin: .zero, size: box) }
        let inset: CGFloat = model.tool == .crop ? m.s(14) : 0      // room for the crop handles
        let k = min((box.width - 2 * inset) / s.width, (box.height - 2 * inset) / s.height)
        let w = s.width * k, h = s.height * k
        return CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
    }
}

private struct PhotoTag: View {
    @Environment(\.metrics) private var m
    let text: String
    var body: some View {
        HStack(spacing: m.s(5)) {
            Circle().fill(.lime).frame(width: m.s(4), height: m.s(4))
            Text(text).mono(7).tracking(0.7).foregroundStyle(.white.opacity(0.86))
        }
        .padding(.horizontal, m.s(9)).frame(height: m.s(24))
        .background(Color.ink.opacity(0.55), in: Capsule()).background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.16)))
    }
}

/// Stands for transparency.
private struct Checkerboard: View {
    @Environment(\.metrics) private var m
    var body: some View {
        Canvas { ctx, size in
            let side = m.s(12)
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.13)))
            for row in 0...Int(size.height / side) {
                for column in 0...Int(size.width / side) where (row + column) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side)), with: .color(Color(white: 0.2)))
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: Studio light

/// The lamp follows the finger; the rings show how far its light reaches.
private struct LightOverlay: View {
    @Environment(\.metrics) private var m
    let model: EditorModel
    let area: CGRect
    @State private var dragging = false

    var body: some View {
        let light = model.state.light ?? StudioLight()
        let v = model.state.geometry.toView(light.position)
        let p = CGPoint(x: area.minX + min(max(v.x, 0), 1) * area.width, y: area.minY + min(max(v.y, 0), 1) * area.height)
        let r = m.s(34 + 0.5 * light.softness)
        ZStack {
            ForEach([1.0, 1.7], id: \.self) { k in
                Circle().stroke(Color.lime.opacity(dragging ? 0.9 : 0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 4])).frame(width: r * 2 * k, height: r * 2 * k).position(p)
            }
            Circle().fill(.white).overlay(Circle().strokeBorder(Color.lime, lineWidth: 3)).frame(width: m.s(28), height: m.s(28)).position(p)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                dragging = true
                let q = CGPoint(x: min(max((g.location.x - area.minX) / area.width, 0), 1), y: min(max((g.location.y - area.minY) / area.height, 0), 1))
                let source = model.state.geometry.toSource(q)
                model.update { $0.light?.position = source }
            }
            .onEnded { _ in dragging = false; model.commit() })
        .accessibilityElement().accessibilityLabel("Light position").accessibilityIdentifier("lamp")
    }
}

// MARK: People

private struct PeopleOverlay: View {
    @Environment(\.metrics) private var m
    let model: EditorModel
    let area: CGRect

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(model.people) { p in
                let r = rect(p.box), on = model.selectedPeople.contains(p.id), color: Color = on ? .coral : .lime
                Button {
                    if on { model.selectedPeople.remove(p.id) } else { model.selectedPeople.insert(p.id) }
                } label: {
                    RoundedRectangle(cornerRadius: m.s(18), style: .continuous).fill(color.opacity(on ? 0.15 : 0.08))
                        .overlay(RoundedRectangle(cornerRadius: m.s(18), style: .continuous).strokeBorder(color, lineWidth: 2))
                        .frame(width: r.width, height: r.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: r.minX, y: r.minY)
                .accessibilityLabel("Person \(p.id)").accessibilityAddTraits(on ? .isSelected : [])

                Text(String(format: "PERSON %02d", p.id)).mono(7).tracking(0.48).foregroundStyle(.ink)
                    .padding(.horizontal, m.s(6)).frame(height: m.s(15))
                    .background(color, in: .rect(cornerRadius: m.s(4)))
                    .offset(x: r.minX + m.s(8), y: min(r.maxY + m.s(4), area.maxY - m.s(23)))
                    .allowsHitTesting(false)
            }
        }
    }
    private func rect(_ box: CGRect) -> CGRect {
        let v = model.state.geometry.toView(box).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !v.isNull else { return .zero }
        return CGRect(x: area.minX + v.minX * area.width, y: area.minY + v.minY * area.height, width: v.width * area.width, height: v.height * area.height)
    }
}

// MARK: Brush

private struct BrushOverlay: View {
    @Environment(\.metrics) private var m
    let model: EditorModel
    let area: CGRect
    @State private var cursor: CGPoint?
    @State private var drawing = false

    private var diameter: CGFloat { m.s(8 + 1.9 * model.brushSize) }

    var body: some View {
        ZStack {
            Canvas { ctx, _ in
                ctx.clip(to: Path(area))
                ctx.opacity = 0.5
                ctx.drawLayer { layer in
                    for s in model.strokes {
                        var path = Path()
                        path.addLines(s.points.map(toScreen))
                        if s.points.count == 1, let p = s.points.first { let q = toScreen(p); path.addLine(to: CGPoint(x: q.x + 0.1, y: q.y)) }
                        layer.stroke(path, with: .color(.lime), style: StrokeStyle(lineWidth: s.width * sourceScale, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            let c = cursor ?? CGPoint(x: area.midX, y: area.midY)
            Circle().fill(Color.lime.opacity(drawing ? 0 : 0.16)).overlay(Circle().stroke(.white, lineWidth: 1))
                .overlay(Circle().fill(.white).frame(width: 4, height: 4))
                .frame(width: diameter, height: diameter).position(c)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                cursor = g.location
                let p = toSource(g.location)
                if drawing { model.strokes[model.strokes.count - 1].points.append(p) } else {
                    drawing = true
                    model.strokes.append(BrushStroke(points: [p], width: diameter / sourceScale))
                }
            }
            .onEnded { _ in drawing = false })
        .accessibilityLabel("Brush area")
    }

    /// Screen points per normalized source width.
    private var sourceScale: CGFloat {
        let g = model.state.geometry
        return g.turns % 2 == 0 ? area.width / g.rect.width : area.height / g.rect.height
    }
    private func toScreen(_ p: CGPoint) -> CGPoint {
        let v = model.state.geometry.toView(p)
        return CGPoint(x: area.minX + v.x * area.width, y: area.minY + v.y * area.height)
    }
    private func toSource(_ p: CGPoint) -> CGPoint {
        model.state.geometry.toSource(CGPoint(x: (p.x - area.minX) / area.width, y: (p.y - area.minY) / area.height))
    }
}

// MARK: Crop

private struct CropOverlay: View {
    let model: EditorModel
    let area: CGRect
    @State private var start: CGRect?

    var body: some View {
        let r = model.state.geometry.rect
        let box = CGRect(x: area.minX + r.minX * area.width, y: area.minY + r.minY * area.height, width: r.width * area.width, height: r.height * area.height)
        ZStack(alignment: .topLeading) {
            Path { p in p.addRect(area); p.addRect(box) }.fill(Color.ink.opacity(0.62), style: FillStyle(eoFill: true))
            Path { p in
                for i in 1...2 {
                    let t = CGFloat(i) / 3
                    p.move(to: CGPoint(x: box.minX + box.width * t, y: box.minY)); p.addLine(to: CGPoint(x: box.minX + box.width * t, y: box.maxY))
                    p.move(to: CGPoint(x: box.minX, y: box.minY + box.height * t)); p.addLine(to: CGPoint(x: box.maxX, y: box.minY + box.height * t))
                }
            }.stroke(.white.opacity(start == nil ? 0.18 : 0.45), lineWidth: 0.7)
            Rectangle().stroke(.white.opacity(0.85), lineWidth: 1).frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY)
                .contentShape(Rectangle())
                .gesture(drag { r0, d in
                    CGRect(x: min(max(r0.minX + d.width, 0), 1 - r0.width), y: min(max(r0.minY + d.height, 0), 1 - r0.height), width: r0.width, height: r0.height)
                })
            ForEach(0..<4, id: \.self) { i in
                let right = i % 2 == 1, bottom = i > 1
                CornerMark().stroke(.lime, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    .frame(width: 20, height: 20)
                    .rotationEffect(.degrees([0, 90, 270, 180][i]))
                    .frame(width: 44, height: 44, alignment: Alignment(horizontal: right ? .leading : .trailing, vertical: bottom ? .top : .bottom))
                    .contentShape(Rectangle())
                    .accessibilityElement().accessibilityLabel("Crop corner").accessibilityIdentifier("cropCorner_\(i)")
                    .position(x: (right ? box.maxX : box.minX) + (right ? 1 : -1) * 2, y: (bottom ? box.maxY : box.minY) + (bottom ? 1 : -1) * 2)
                    .gesture(drag { r0, d in resize(r0, d, right: right, bottom: bottom) })
            }
        }
    }

    private struct CornerMark: Shape {      // top-left corner
        func path(in r: CGRect) -> Path {
            Path { $0.move(to: CGPoint(x: r.minX, y: r.maxY)); $0.addLine(to: CGPoint(x: r.minX, y: r.minY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.minY)) }
        }
    }

    private func drag(_ f: @escaping (CGRect, CGSize) -> CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { g in
                let r0 = start ?? model.state.geometry.rect
                start = r0
                let d = CGSize(width: g.translation.width / area.width, height: g.translation.height / area.height)
                model.update { $0.geometry.rect = f(r0, d) }
            }
            .onEnded { _ in start = nil; model.commit() }
    }

    private func resize(_ r: CGRect, _ d: CGSize, right: Bool, bottom: Bool) -> CGRect {
        let minSide: CGFloat = 0.12
        let maxW = right ? 1 - r.minX : r.maxX, maxH = bottom ? 1 - r.minY : r.maxY
        var w = min(max(r.width + (right ? d.width : -d.width), minSide), maxW)
        var h = min(max(r.height + (bottom ? d.height : -d.height), minSide), maxH)
        if let v = model.state.geometry.ratio.value {
            let k = (area.width / area.height) / v            // normalized height per normalized width
            h = w * k
            if h > maxH { h = maxH; w = h / k }
        }
        return CGRect(x: right ? r.minX : r.maxX - w, y: bottom ? r.minY : r.maxY - h, width: w, height: h)
    }
}
