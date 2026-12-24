import CoreGraphics
import Foundation

enum EditorTool: String, CaseIterable, Identifiable {
    case adjust, filters, retouch, remove, background, light, vhs, crop, frame
    var id: Self { self }
    var title: String {
        switch self {
        case .background: "Change Background"
        case .light: "Studio Light"
        case .vhs: "VHS"
        default: rawValue.capitalized
        }
    }
    /// Title of the editor; there is less room next to the buttons.
    var header: String { self == .background ? "Background" : title }
    /// Label in the tool bar.
    var short: String { self == .vhs ? "VHS" : rawValue.capitalized }
    var icon: String { "ic_" + rawValue }
    /// Paid tools. All others are free without limits. Keep in step with `EditState.usesProTools`.
    var isPro: Bool {
        switch self {
        case .retouch, .remove, .background, .light, .vhs: true
        case .adjust, .filters, .crop, .frame: false
        }
    }
}
enum AdjustKind: String, CaseIterable, Codable, Identifiable {
    case brightness, saturation, exposure, contrast, highlights, shadows
    var id: Self { self }
    var title: String { rawValue.capitalized }
}
enum RetouchKind: String, CaseIterable, Codable, Identifiable {
    case smooth, details, brighten, wrinkles, eyes, whiten, tan
    var id: Self { self }
    var title: String { rawValue.capitalized }
}
enum FilterKind: String, CaseIterable, Codable, Identifiable {
    case original, natural, matte, soft, studio, drama
    var id: Self { self }
    var title: String { rawValue.capitalized }
}
enum FrameKind: String, CaseIterable, Codable, Identifiable {
    case none, white, black, cream, lime, blur
    var id: Self { self }
    var title: String { rawValue.capitalized }
}
enum RemoveMode: String, CaseIterable, Identifiable {
    case brush, background, people
    var id: Self { self }
    var title: String { rawValue.capitalized }
}
enum CropRatio: String, CaseIterable, Codable, Identifiable {
    case free = "Free", r1x1 = "1:1", r3x4 = "3:4", r4x3 = "4:3", r9x16 = "9:16", r16x9 = "16:9", r2x3 = "2:3", r3x2 = "3:2"
    var id: Self { self }
    /// width / height
    var value: CGFloat? {
        let p = rawValue.split(separator: ":").compactMap { Double($0) }
        return p.count == 2 ? CGFloat(p[0] / p[1]) : nil
    }
}

/// Rotation, flips and the crop rectangle. All rectangles are normalized with a top-left origin.
struct Geometry: Codable, Equatable {
    /// Mirror first, then `turns` clockwise quarter turns.
    var mirrored = false
    var turns = 0
    var rect = CGRect(x: 0, y: 0, width: 1, height: 1)
    var ratio: CropRatio = .free

    mutating func rotateRight() {
        turns = (turns + 1) % 4
        rect = CGRect(x: 1 - rect.maxY, y: rect.minX, width: rect.height, height: rect.width)
        if ratio != .r1x1 { ratio = .free }
    }
    mutating func rotateLeft() { for _ in 0..<3 { rotateRight() } }
    mutating func flipHorizontal() {
        turns = (4 - turns) % 4; mirrored.toggle()
        rect.origin.x = 1 - rect.maxX
    }
    mutating func flipVertical() {
        flipHorizontal(); turns = (turns + 2) % 4
        rect.origin.x = 1 - rect.maxX          // undo the horizontal mirror of the rect…
        rect.origin.y = 1 - rect.maxY          // …and mirror it vertically instead
    }

    func orientedSize(_ s: CGSize) -> CGSize { turns % 2 == 0 ? s : CGSize(width: s.height, height: s.width) }
    func outputSize(_ s: CGSize) -> CGSize {
        let o = orientedSize(s); return CGSize(width: o.width * rect.width, height: o.height * rect.height)
    }

    /// Largest centred rectangle of the ratio inside the oriented image.
    mutating func apply(_ r: CropRatio, imageSize: CGSize) {
        ratio = r
        guard let v = r.value else { rect = CGRect(x: 0, y: 0, width: 1, height: 1); return }
        let o = orientedSize(imageSize), have = o.width / o.height
        let w = have > v ? v / have : 1, h = have > v ? 1 : have / v
        rect = CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
    }

    /// Point in the source photo → point in the edited (oriented and cropped) photo.
    func toView(_ p: CGPoint) -> CGPoint {
        var q = mirrored ? CGPoint(x: 1 - p.x, y: p.y) : p
        for _ in 0..<turns { q = CGPoint(x: 1 - q.y, y: q.x) }
        return CGPoint(x: (q.x - rect.minX) / rect.width, y: (q.y - rect.minY) / rect.height)
    }
    func toSource(_ p: CGPoint) -> CGPoint {
        var q = CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + p.y * rect.height)
        for _ in 0..<turns { q = CGPoint(x: q.y, y: 1 - q.x) }
        return mirrored ? CGPoint(x: 1 - q.x, y: q.y) : q
    }
    func toView(_ r: CGRect) -> CGRect {
        let a = toView(CGPoint(x: r.minX, y: r.minY)), b = toView(CGPoint(x: r.maxX, y: r.maxY))
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

enum TanShade: String, CaseIterable, Codable, Identifiable {
    case light, medium, deep
    var id: Self { self }
    var title: String { rawValue.capitalized }
}

struct StudioLight: Codable, Equatable {
    enum Preset: String, CaseIterable, Codable, Identifiable {
        case natural, studio, softbox, rim, warm
        var id: Self { self }
        var title: String { self == .softbox ? "Soft box" : rawValue.capitalized }
    }
    var preset: Preset = .studio
    var intensity: Double = 60
    var softness: Double = 45
    /// Where the lamp is: normalized source coordinates, top-left origin.
    var position = CGPoint(x: 0.2, y: 0.2)
}

struct VHSEffect: Codable, Equatable {
    enum Kind: String, CaseIterable, Codable, Identifiable {
        case tape, glitch, camcorder
        var id: Self { self }
        var title: String { rawValue.capitalized }
    }
    var kind: Kind = .tape
    var distortion: Double = 40
    var noise: Double = 25
    var stamp = true
    /// Printed on the picture; fixed when the effect is added, so the photo does not change tomorrow.
    var date = VHSEffect.today

    static var today: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "MMM d yyyy"
        return f.string(from: Date()).uppercased()
    }
}

enum BackgroundFill: Codable, Equatable {
    enum Gradient: String, CaseIterable, Codable, Identifiable {
        case sunset, lime, violet, night, candy
        var id: Self { self }
        var title: String { rawValue.capitalized }
        /// Top-left and bottom-right color (from the Figma file).
        var colors: (String, String) {
            switch self {
            case .sunset: ("FF7A59", "FFC24B")
            case .lime: ("E7FC03", "2EE6C5")
            case .violet: ("7C5CFF", "00CEC9")
            case .night: ("2F2C32", "0E0C0F")
            case .candy: ("FFD6E8", "C3B5FF")
            }
        }
    }
    case color(String)              // RRGGBB
    case gradient(Gradient)
    case photo(Data)
    case clear

    static let swatches = ["E7FC03", "FFFFFF", "0E0C0F", "FF7A59", "7C5CFF", "2EE6C5", "FFD6E8"]
    var title: String {
        switch self {
        case .color: "Color"
        case .gradient: "Gradient"
        case .photo: "Photo"
        case .clear: "Clear"
        }
    }
    static func rgb(_ hex: String) -> (Double, Double, Double) {
        let v = Int(hex, radix: 16) ?? 0
        return (Double(v >> 16 & 255) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255)
    }
}

/// The complete, non-destructive recipe of one photo.
struct EditState: Codable, Equatable {
    var adjust: [String: Double] = [:]          // -100…100
    var retouch: [String: Double] = [:]         // 0…100
    var filter: FilterKind = .original
    var filterIntensity: Double = 100
    var geometry = Geometry()
    var frame: FrameKind = .none
    var frameWidth: Double = 30                 // 0…100
    /// Which version of the source photo to use; grows by one with every removal.
    var revision = 0
    // Optional, so that projects saved by earlier versions still open.
    var tanShade: TanShade?
    var background: BackgroundFill?
    var light: StudioLight?
    var vhs: VHSEffect?

    subscript(_ k: AdjustKind) -> Double {
        get { adjust[k.rawValue] ?? 0 }
        set { adjust[k.rawValue] = newValue == 0 ? nil : newValue }
    }
    subscript(_ k: RetouchKind) -> Double {
        get { retouch[k.rawValue] ?? 0 }
        set { retouch[k.rawValue] = newValue == 0 ? nil : newValue }
    }
    var usesProTools: Bool {
        !retouch.isEmpty || revision > 0 || background != nil || light != nil || vhs != nil
    }
}
