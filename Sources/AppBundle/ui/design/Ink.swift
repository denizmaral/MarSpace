import SwiftUI

/// A color of the design, for light and dark. Black and white: a color on the screen means something
struct Ink: ShapeStyle {
    /// 0xRRGGBBAA
    let light: UInt32
    let dark: UInt32

    func resolve(in environment: EnvironmentValues) -> Color {
        let value = environment.colorScheme == .dark ? dark : light
        func part(_ shift: UInt32) -> Double { Double((value >> shift) & 0xFF) / 255 }
        return Color(.sRGB, red: part(24), green: part(16), blue: part(8), opacity: part(0))
    }
}

extension ShapeStyle where Self == Ink {
    /// The one ground that everything stands on
    static var ground: Ink { Ink(light: 0xFFFF_FFFF, dark: 0x0000_00FF) }
    /// The dots of the ground of the map
    static var dots: Ink { Ink(light: 0x0000_0021, dark: 0xFFFF_FF24) }

    /// The desktop of a workspace, and the windows on it
    static var desktop: Ink { Ink(light: 0xEFEF_F2FF, dark: 0x1717_19FF) }
    static var windowFill: Ink { Ink(light: 0xFFFF_FFFF, dark: 0x2E2E_31FF) }
    static var windowEdge: Ink { Ink(light: 0x0000_0021, dark: 0xFFFF_FF1F) }

    /// A box of rows, and what stands on it
    static var pane: Ink { Ink(light: 0xF5F5_F7FF, dark: 0x1515_17FF) }
    static var raised: Ink { Ink(light: 0xFFFF_FFFF, dark: 0x2C2C_2FFF) }
    static var well: Ink { Ink(light: 0xE6E6_EBFF, dark: 0x2A2A_2DFF) }
    /// The chosen part of a well
    static var chosen: Ink { Ink(light: 0xFFFF_FFFF, dark: 0x5A5A_5FFF) }
    /// Under the knob of a switch that is off, and of a slider
    static var track: Ink { Ink(light: 0xD5D5_DBFF, dark: 0x4848_4CFF) }
    /// Dialogs and popovers: opaque, a step lighter than the ground in the dark
    static var floating: Ink { Ink(light: 0xFFFF_FFFF, dark: 0x1C1C_1EFF) }

    static var text: Ink { Ink(light: 0x1D1D_1FFF, dark: 0xF5F5_F7FF) }
    /// Both read at 4.5:1 or more on every surface
    static var quiet: Ink { Ink(light: 0x5858_5DFF, dark: 0xAEAE_B2FF) }
    static var faint: Ink { Ink(light: 0x6868_6DFF, dark: 0x8E8E_93FF) }

    static var line: Ink { Ink(light: 0x0000_0014, dark: 0xFFFF_FF17) }
    static var lineStrong: Ink { Ink(light: 0x0000_0029, dark: 0xFFFF_FF33) }

    /// The opposite of the ground: what is chosen, and the one main button
    static var accent: Ink { Ink(light: 0x0000_00FF, dark: 0xFFFF_FFFF) }
    static var onAccent: Ink { Ink(light: 0xFFFF_FFFF, dark: 0x0000_00FF) }

    static var good: Ink { Ink(light: 0x34C7_59FF, dark: 0x30D1_58FF) }
    static var waiting: Ink { Ink(light: 0xFF95_00FF, dark: 0xFF9F_0AFF) }
    static var shade: Ink { Ink(light: 0x0000_002E, dark: 0x0000_00CC) }
}

/// The corners: the larger the thing, the rounder
enum Corner {
    /// The tiles of the mark of MarSpace
    static let mark: CGFloat = 2.5
    /// A window in a small picture
    static let miniature: CGFloat = 5
    /// What stands where an app has its icon
    static let face: CGFloat = 7
    static let cap: CGFloat = 8
    static let highlight: CGFloat = 10
    static let key: CGFloat = 11
    /// A small picture of a screen
    static let picture: CGFloat = 13
    static let pane: CGFloat = 20
    static let dialog: CGFloat = 26
}

/// The type scale. No other size
extension Font {
    static let micro = Font.system(size: 11, weight: .medium)
    static let caption13 = Font.system(size: 13)
    static let body14 = Font.system(size: 14)
    static let subtitle = Font.system(size: 15, weight: .semibold)
    static let search = Font.system(size: 18)
    static let heading = Font.system(size: 26, weight: .semibold)
    /// The name of a workspace, once one is close to it
    static let hero = Font.system(size: 64, weight: .semibold)

    // What is drawn larger and smaller with the thing that it's on

    /// A symbol that stands for the icon of an app
    static func symbol(inPlaceOfAnIcon side: CGFloat) -> Font { .system(size: side * 0.65) }
    /// - Parameter unit: the side of a key with a letter
    static func key(_ unit: CGFloat) -> Font { .system(size: unit * 0.24, weight: .medium) }
    /// Under the picture of what the key does
    static func keyWithPicture(_ unit: CGFloat) -> Font { .system(size: unit * 0.19, weight: .semibold) }
}
