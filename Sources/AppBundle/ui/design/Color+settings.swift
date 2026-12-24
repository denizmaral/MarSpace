import AppKit
import SwiftUI

extension BorderColor {
    var style: AnyShapeStyle {
        switch self {
            case .solid(let color): AnyShapeStyle(color.color)
            case .gradient(let start, let end, let direction):
                AnyShapeStyle(LinearGradient(
                    colors: [start.color, end.color],
                    startPoint: direction == .topLeftToBottomRight ? .topLeading : .topTrailing,
                    endPoint: direction == .topLeftToBottomRight ? .bottomTrailing : .bottomLeading,
                ))
        }
    }
}

extension ARGB {
    var color: Color {
        Color(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: Double((value >> 24) & 0xFF) / 255,
        )
    }

    init(_ color: Color) {
        let nsColor = NSColor(color).usingColorSpace(.sRGB) ?? .white
        func byte(_ component: CGFloat) -> UInt32 { UInt32((min(max(component, 0), 1) * 255).rounded()) }
        self.init(byte(nsColor.alphaComponent) << 24 | byte(nsColor.redComponent) << 16 | byte(nsColor.greenComponent) << 8
            | byte(nsColor.blueComponent))
    }
}
