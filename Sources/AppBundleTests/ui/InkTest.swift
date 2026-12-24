@testable import AppBundle
import Common
import Foundation
import Testing

/// What is written can be read on whatever it stands on
struct InkTest {
    /// WCAG 2: the contrast of normal text
    private static let readable = 4.5
    private static let surfaces: [(name: String, Ink)] = [
        ("ground", .ground), ("desktop", .desktop), ("windowFill", .windowFill), ("pane", .pane), ("raised", .raised), ("well", .well), ("floating", .floating),
    ]

    @Test(arguments: [("text", .text), ("quiet", .quiet), ("faint", .faint)] as [(String, Ink)])
    func testInksAreReadable(_ name: String, _ ink: Ink) {
        for (surface, ground) in Self.surfaces {
            for value in [\Ink.light, \.dark] {
                let contrast = Self.contrast(ink[keyPath: value], ground[keyPath: value])
                #expect(contrast >= Self.readable, "\(name) on \(surface), \(value): \(contrast)")
            }
        }
    }

    @Test func testTheChosenPartOfAControlIsReadable() {
        for value in [\Ink.light, \.dark] {
            let (text, chosen): (Ink, Ink) = (.text, .chosen)
            #expect(Self.contrast(text[keyPath: value], chosen[keyPath: value]) >= Self.readable)
        }
    }

    private static func contrast(_ one: UInt32, _ other: UInt32) -> Double {
        let (dark, light) = (min(luminance(one), luminance(other)), max(luminance(one), luminance(other)))
        return (light + 0.05) / (dark + 0.05)
    }

    /// 0xRRGGBBAA, opaque
    private static func luminance(_ color: UInt32) -> Double {
        func part(_ shift: UInt32) -> Double {
            let value = Double((color >> shift) & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * part(24) + 0.7152 * part(16) + 0.0722 * part(8)
    }
}
