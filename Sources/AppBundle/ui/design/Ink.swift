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
    /// Both read at 4.5:1 or more on every surface but `chosen`, which has `text` (`InkTest`)
    static var quiet: Ink { Ink(light: 0x5858_5DFF, dark: 0xAEAE_B2FF) }
    static var faint: Ink { Ink(light: 0x6666_6BFF, dark: 0x9696_9BFF) }

    static var line: Ink { Ink(light: 0x0000_0014, dark: 0xFFFF_FF17) }
    static var lineStrong: Ink { Ink(light: 0x0000_0029, dark: 0xFFFF_FF33) }

    /// The opposite of the ground: what is chosen, and the one main button
    static var accent: Ink { Ink(light: 0x0000_00FF, dark: 0xFFFF_FFFF) }
    static var onAccent: Ink { Ink(light: 0xFFFF_FFFF, dark: 0x0000_00FF) }

    static var good: Ink { Ink(light: 0x34C7_59FF, dark: 0x30D1_58FF) }
    static var waiting: Ink { Ink(light: 0xFF95_00FF, dark: 0xFF9F_0AFF) }
    static var shade: Ink { Ink(light: 0x0000_002E, dark: 0x0000_00CC) }
}

extension ShapeStyle where Self == Color {
    /// The accent color of macOS, which the user chose: what is switched on, and where something that is held lands
    static var colorOfTheUser: Color { Color(nsColor: .controlAccentColor) }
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

    // What is drawn larger and smaller with the thing that it's on

    /// The tops of a low key would be half circles
    static func key(ofHeight height: CGFloat) -> CGFloat { min(key, height * 0.26) }

    /// A window on a picture. To scale one wouldn't see that it has round corners: on the map it's a tenth as large as on the screen
    /// - Parameter radius: on the screen. 0: the user wants none
    /// - Parameter scale: points of the picture per point of the screen
    static func window(_ radius: CGFloat, scale: CGFloat) -> CGFloat { radius == 0 ? 0 : max(radius * scale * 2.2, miniature) }

    /// The screen on a picture: it goes around the corners of its windows
    static func screen(around window: CGFloat) -> CGFloat { max(window + 2, face) }
}

/// How thick a line around something is
enum Line {
    static let thin: CGFloat = 1
    /// Around what is chosen, and where something lands that the mouse carries
    static let strong: CGFloat = 2
    /// Around a window on a picture. Less than a point: the many small ones on the map would be a grid otherwise
    static let windowEdge: CGFloat = 0.75
    /// Thinner, a line has no color that one could tell
    static let colored: CGFloat = 1.5
    /// Around the place that a carried window gets, in the color of the border
    static let slot = colored

    /// The border of the focused window on a picture, a little stronger than to scale
    static func ring(_ width: CGFloat, scale: CGFloat) -> CGFloat { max(width * scale * 1.4, colored) }
}

/// How much is left of something that steps back
enum Pale {
    /// The map while MarSpace is off: one still finds a window on it
    static let off = 0.45
    /// The label of a key that does nothing with these modifier keys
    static let idle = 0.55
    /// The ground of a row under the mouse, where the chosen one has all of it
    static let pointed = 0.5
    /// A workspace on the map while the mouse carries it: it's in the hand, and one still sees what is on it
    static let carried = 0.35
    /// The place that a carried window gets: the windows around it and the carried one over it stay clearer
    static let slot = 0.14
    /// The third tile of the mark of MarSpace, which the other two stand out from
    static let tileOfTheMark = 0.45
}

/// How far something is over what it stands on: the farther, the larger and lower its shadow. No other shadow
struct Elevation {
    let opacity: Double
    let radius: CGFloat
    let y: CGFloat

    /// The chosen part of a control
    static let part = Elevation(opacity: 0.12, radius: 1.5, y: 0.5)
    static let knob = Elevation(opacity: 0.25, radius: 2, y: 1)
    /// What the mouse is over
    static let pointed = Elevation(opacity: 0.28, radius: 18, y: 10)
    /// What the mouse carries
    static let carried = Elevation(opacity: 0.35, radius: 14, y: 8)
    static let note = floating(16)
    static let popover = floating(24)
    static let dialog = floating(40)

    private static func floating(_ radius: CGFloat) -> Elevation { Elevation(opacity: 0.35, radius: radius, y: radius / 2) }

    /// A window in front of another one on a picture: like a carried one, and smaller with a window that is lower than 175 points.
    /// By eye: the whole shadow under a small window on the map would cover the windows around it
    static func window(ofHeight height: CGFloat) -> Elevation {
        let part = min(height / 175, 1)
        return Elevation(opacity: carried.opacity, radius: carried.radius * part, y: carried.y * part)
    }

    /// How far the shadow goes at most
    var reach: CGFloat { radius + y }
}

extension View {
    func elevated(_ elevation: Elevation, _ isElevated: Bool = true) -> some View {
        shadow(color: .black.opacity(isElevated ? elevation.opacity : 0), radius: elevation.radius, y: elevation.y)
    }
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
