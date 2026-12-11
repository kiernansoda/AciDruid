import SwiftUI
import CoreText

// Port of src/ui/theme.ts and skin.ts: ligne-claire palette, flat fills, hard offset shadows.

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

enum Palette {
    static let ink = Color(hex: 0xF0E75E)        // faceplate yellow
    static let panel = Color(hex: 0xFFF9C9)
    static let line = Color(hex: 0x141414)       // outline / dark fill
    static let led = Color(hex: 0xE89A00)
    static let current = Color(hex: 0x3FAE3A)
    static let v1 = Color(hex: 0xFFF0A0), v2 = Color(hex: 0xFFE14A), v3 = Color(hex: 0xF7C600)
    static let ctl = Color(hex: 0xFFFDEA)
    static let stepA = Color(hex: 0xFFFDEA), stepB = Color(hex: 0xF3EDB0)
    static let onDark = Color(hex: 0xFFFBE0)
    static let bass = Color(hex: 0x2E9E3F)
    static let bassAccent = Color(hex: 0x7DDC5C)
    static let velocity: [Color] = [.clear, v1, v2, v3, led]
    static let helpInk = Color(hex: 0x4A4A2A)
    static let drumTint = Color(hex: 0xFFE97A)
    static let bassTint = Color(hex: 0xB8ECAB)
}

enum Fonts {
    static let display = "PirataOne-Regular"

    static func register() {
        guard let url = Bundle.main.url(forResource: "PirataOne_400Regular", withExtension: "ttf") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}

/// Outlined, flat-filled surface with a hard offset "ink" shadow and comic-paper grain.
struct InkSurface: ViewModifier {
    var fill: Color
    var radius: CGFloat = 10
    var lineWidth: CGFloat = 2
    var pressed = false
    var paper = true

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius).fill(fill)
                    .overlay { if paper { PaperTexture().clipShape(RoundedRectangle(cornerRadius: radius)) } }
            )
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Palette.line, lineWidth: lineWidth))
            // Hard ink shadow: a dark copy of the shape, offset down, behind the surface (text is not shadowed).
            .background(
                RoundedRectangle(cornerRadius: radius).fill(Palette.line).offset(y: pressed ? 0 : 3)
            )
            .offset(y: pressed ? 3 : 0)
    }
}

extension View {
    func inkSurface(_ fill: Color, radius: CGFloat = 10, pressed: Bool = false, paper: Bool = true) -> some View {
        modifier(InkSurface(fill: fill, radius: radius, pressed: pressed, paper: paper))
    }
}

struct PaperTexture: View {
    var body: some View {
        if let image = Self.image {
            Image(uiImage: image).resizable().opacity(0.9).allowsHitTesting(false)
        }
    }
    private static let image: UIImage? = Bundle.main.url(forResource: "paper-texture", withExtension: "png")
        .flatMap { try? Data(contentsOf: $0) }.flatMap(UIImage.init(data:))
}

struct SwampBackground: View {
    var body: some View {
        ZStack {
            Palette.ink
            if let image = Self.image {
                Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
    }
    private static let image: UIImage? = Bundle.main.url(forResource: "swamp-bg", withExtension: "png")
        .flatMap { try? Data(contentsOf: $0) }.flatMap(UIImage.init(data:))
}
