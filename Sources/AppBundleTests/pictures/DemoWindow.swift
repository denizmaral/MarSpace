@testable import AppBundle
import SwiftUI

/// A window of an app on the invented desk: the title bar, and something believable in it. No picture of a real app
struct DemoWindow: View {
    let app: DemoDesk.App
    let title: String
    let isFocused: Bool
    let corner: CGFloat
    static let titleBar: CGFloat = 34
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let ink: Color = isDark ? .white : .black
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 8) {
                    ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) { color in
                        Circle().fill(isFocused ? Color(rgb: color) : ink.opacity(0.18)).frame(width: 12, height: 12)
                    }
                    Spacer()
                }
                .padding(.leading, 13)
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.opacity(isFocused ? 0.85 : 0.45)).lineLimit(1).padding(.horizontal, 74)
            }
            .frame(height: Self.titleBar)
            Color.clear.overlay(alignment: .topLeading) { content }.clipped() // As much of it as fits into the window
        }
        .background(ground)
        .clipShape(shape)
        .overlay { shape.strokeBorder(isDark ? .white.opacity(0.22) : .black.opacity(0.14), lineWidth: 0.75) }
    }

    /// Whoever writes software has it dark, also on a light Mac
    private var isDark: Bool { scheme == .dark || app == .terminal || app == .xcode }
    private var ground: Color {
        switch app {
            case .terminal: Color(rgb: 0x15171F)
            case .xcode: Color(rgb: 0x1F2230)
            case .notes: Color(light: 0xFFFDF5, dark: 0x28282B)
            default: Color(light: 0xFBFBFD, dark: 0x242529)
        }
    }

    @ViewBuilder private var content: some View {
        switch app {
            case .terminal: TerminalLines(lines: title.hasPrefix("git") ? TerminalLines.log : TerminalLines.tests)
            case .xcode: SourceCode()
            case .safari: WebPage(isTimetable: title.hasPrefix("Train"))
            case .notes: PackingList()
            case .mail, .messages: MailList()
            case .calendar: WeekPlan()
            case .photos, .music: PhotoGrid()
            case .maps: TrailMap()
            case .preview: Paper()
        }
    }
}

private struct TerminalLines: View {
    let lines: [(Color, String)]

    private static let (plain, good, quiet, prompt) = (Color(rgb: 0xE4E7F2), Color(rgb: 0x5BE49B), Color(rgb: 0x8C93A8), Color(rgb: 0x6FC8FF))
    static let tests: [(Color, String)] = [
        (prompt, "~/Weather % swift test"), (quiet, "Building for debugging..."), (quiet, "Build complete!"),
        (good, "✔ Rain in the evening"), (good, "✔ Wind from the west"), (good, "✔ Snow above the tree line"), (good, "✔ Sunrise in Zürich"),
        (good, "✔ Fog in the valley"), (plain, "All tests passed"), (prompt, "~/Weather % █"),
    ]
    static let log: [(Color, String)] = [
        (prompt, "~/Weather % git log --oneline"), (plain, "a41f0c2  Fog has a symbol"), (plain, "97be3d8  Wind in km/h"), (plain, "5c02e1a  Sunrise and sunset"),
        (plain, "e8d7714  Rain by the hour"), (plain, "1b9a6f0  First forecast"), (prompt, "~/Weather % █"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(lines.indices, id: \.self) { Text(lines[$0].1).foregroundStyle(lines[$0].0) }
        }
        .font(.system(size: 14, design: .monospaced)).lineLimit(1).padding(.horizontal, 16).padding(.top, 6)
    }
}

private struct SourceCode: View {
    private static let (word, type, plain, text, note) = (Color(rgb: 0xFF7AB2), Color(rgb: 0x6BDFFF), Color(rgb: 0xE4E7F2), Color(rgb: 0xFF8170), Color(rgb: 0x7F8C98))
    private static let lines: [[(Color, String)]] = [
        [(note, "/// What the sky does in the next hour")],
        [(word, "struct "), (type, "Forecast"), (plain, " {")],
        [(word, "    let "), (plain, "time: "), (type, "Date")],
        [(word, "    let "), (plain, "sky: "), (type, "Sky")],
        [(word, "    let "), (plain, "wind: "), (type, "Speed")],
        [],
        [(word, "    var "), (plain, "advice: "), (type, "String"), (plain, " {")],
        [(word, "        switch "), (plain, "sky {")],
        [(word, "            case "), (plain, ".rain: "), (text, "\"Take an umbrella\"")],
        [(word, "            case "), (plain, ".snow: "), (text, "\"Take the skis\"")],
        [(word, "            case "), (plain, ".sun: "), (text, "\"Take the day off\"")],
        [(plain, "        }")], [(plain, "    }")], [(plain, "}")],
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Self.lines.indices, id: \.self) { index in
                HStack(spacing: 14) {
                    Text("\(index + 1)").foregroundStyle(.white.opacity(0.25)).frame(width: 20, alignment: .trailing)
                    HStack(spacing: 0) { ForEach(Self.lines[index].indices, id: \.self) { Text(Self.lines[index][$0].1).foregroundStyle(Self.lines[index][$0].0) } }
                }
                .frame(height: 17)
            }
        }
        .font(.system(size: 14, design: .monospaced)).lineLimit(1).fixedSize().padding(.leading, 6).padding(.top, 6)
    }
}

private struct WebPage: View {
    let isTimetable: Bool
    @Environment(\.colorScheme) private var scheme
    private var isDark: Bool { scheme == .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule().fill(Color.ink.opacity(0.06)).frame(height: 26).frame(maxWidth: 380)
                .overlay { Text(isTimetable ? "timetable.example" : "weather.example").font(.system(size: 12)).foregroundStyle(Color.ink.opacity(0.5)) }
                .frame(maxWidth: .infinity).padding(.bottom, 10).padding(.horizontal, 16)
            if isTimetable { departures } else { forecast }
        }
    }

    private static let days = [("Mon", "sun.max.fill", "14°"), ("Tue", "cloud.sun.fill", "13°"), ("Wed", "cloud.fill", "9°"), ("Thu", "cloud.rain.fill", "8°"), ("Fri", "sun.max.fill", "12°")]

    private var forecast: some View {
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 0) {
                now
                Spacer(minLength: 12)
                week
            }
            now
        }
        .foregroundStyle(.white).lineLimit(1).padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Landscape(sky: isDark ? [0x142B5C, 0x3F6FB0] : [0x3F8FEA, 0x9FD2FF], hills: isDark ? [0x35558A, 0x233D69, 0x16294C] : [0x6E93C9, 0x47699F, 0x2C4A78]))
    }

    private var now: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Zürich").font(.system(size: 17, weight: .semibold))
            Text("14°").font(.system(size: 64, weight: .light))
            Text("Clear until the evening").font(.system(size: 16, weight: .medium))
        }
    }

    private var week: some View {
        HStack(spacing: 0) {
            ForEach(Self.days, id: \.0) { day, sky, warmth in
                VStack(spacing: 8) {
                    Text(day).font(.system(size: 13, weight: .medium)).opacity(0.85)
                    Image(systemName: sky).symbolRenderingMode(.multicolor).font(.system(size: 22)).frame(height: 26)
                    Text(warmth).font(.system(size: 15, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 14).background(Color(rgb: 0x16305A).opacity(0.55), in: .rect(cornerRadius: 14))
    }

    private var departures: some View {
        VStack(spacing: 0) {
            ForEach([("08:02", "Bern", "7"), ("08:09", "Luzern", "4"), ("08:15", "Chur", "9"), ("08:31", "St. Gallen", "6"), ("08:32", "Basel", "12"), ("08:47", "Lugano", "8")], id: \.0) { time, place, track in
                HStack(spacing: 18) {
                    Text(time).monospacedDigit().foregroundStyle(Color.ink.opacity(0.55))
                    Text(place).fontWeight(.semibold).foregroundStyle(Color.ink.opacity(0.85))
                    Spacer()
                    Text(track).foregroundStyle(Color.ink.opacity(0.55))
                }
                .font(.system(size: 15)).padding(.horizontal, 22).frame(height: 40)
                Rectangle().fill(Color.ink.opacity(0.07)).frame(height: 1).padding(.leading, 22)
            }
        }
    }
}

/// Hills under a sky
private struct Landscape: View {
    let sky: [UInt32]
    let hills: [UInt32]

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: sky.map { Color(rgb: $0) }, startPoint: .top, endPoint: .bottom)
                ForEach(hills.indices, id: \.self) { index in
                    Path { path in
                        let (width, height) = (proxy.size.width, proxy.size.height)
                        let top = height * (0.42 + 0.17 * Double(index))
                        path.move(to: CGPoint(x: 0, y: height))
                        for step in 0 ... 40 {
                            let x = Double(step) / 40
                            let wave = sin(x * (5 + 2 * Double(index)) + Double(index) * 2.1) * 0.10 + sin(x * 13 + Double(index)) * 0.03
                            path.addLine(to: CGPoint(x: x * width, y: top + wave * height))
                        }
                        path.addLine(to: CGPoint(x: width, y: height))
                    }
                    .fill(Color(rgb: hills[index]))
                }
            }
        }
        .clipped()
    }
}

private struct PackingList: View {
    private static let items = [("Rain jacket", true), ("Map and compass", true), ("Two pairs of socks", true), ("Cheese and bread", false), ("Tea", false), ("Book for the hut", false)]

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("For the weekend").font(.system(size: 25, weight: .bold)).foregroundStyle(Color.ink.opacity(0.85))
            ForEach(Self.items, id: \.0) { item, isDone in
                HStack(spacing: 11) {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "circle").foregroundStyle(isDone ? Color(rgb: 0xF2B90D) : Color.ink.opacity(0.3)).font(.system(size: 17))
                    Text(item).font(.system(size: 16)).foregroundStyle(Color.ink.opacity(isDone ? 0.4 : 0.8))
                }
            }
        }
        .lineLimit(1).padding(.horizontal, 24).padding(.top, 8)
    }
}

private struct MailList: View {
    private static let mails = [
        ("Anna", "Saturday?", "The hut has two beds left. Shall I book them?"), ("Library", "Your book is here", "You can pick it up until Friday"),
        ("Tim", "Photos from the lake", "The third one is my favorite"), ("Bike shop", "It's ready", "New brakes, and the bell rings again"),
        ("Mia", "Recipe", "It needs less salt than you think"), ("Choir", "New time", "We start at seven from next week on"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ForEach(Self.mails.indices, id: \.self) { index in
                    let mail = Self.mails[index]
                    VStack(alignment: .leading, spacing: 3) {
                        Text(mail.0).font(.system(size: 15, weight: .semibold))
                        Text(mail.1).font(.system(size: 14))
                        Text(mail.2).font(.system(size: 13)).opacity(0.6)
                    }
                    .foregroundStyle(index == 0 ? .white : Color.ink.opacity(0.85))
                    .lineLimit(1).padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                    .background(index == 0 ? Color(rgb: 0x1A7CFF) : .clear, in: .rect(cornerRadius: 9)).padding(.horizontal, 8)
                }
            }
            .frame(width: 330)
            Rectangle().fill(Color.ink.opacity(0.08)).frame(width: 1)
            VStack(alignment: .leading, spacing: 14) {
                Text("Saturday?").font(.system(size: 24, weight: .bold))
                Text("The hut has two beds left. Shall I book them?\n\nThe weather looks good until the evening, and the first train leaves at two minutes past eight.\n\nAnna")
                    .font(.system(size: 16)).lineSpacing(5)
            }
            .foregroundStyle(Color.ink.opacity(0.85)).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private struct WeekPlan: View {
    private static let events: [(day: Int, from: Double, hours: Double, String, UInt32)] = [
        (0, 1, 1.5, "Plan the week", 0x1A7CFF), (1, 3, 2, "Dentist", 0xFF6B57), (2, 1.5, 3, "Write", 0x25B36A), (3, 4, 1.5, "Choir", 0x9B5DE5), (4, 0.5, 5, "Hiking", 0xF29F05),
    ]

    var body: some View {
        GeometryReader { proxy in
            let (width, hour) = ((proxy.size.width - 24) / 5, (proxy.size.height - 40) / 7)
            ZStack(alignment: .topLeading) {
                ForEach(0 ..< 5, id: \.self) { day in
                    Text(["Mon", "Tue", "Wed", "Thu", "Fri"][day]).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink.opacity(0.6))
                        .frame(width: width).offset(x: 12 + CGFloat(day) * width)
                }
                ForEach(0 ..< 7, id: \.self) { Rectangle().fill(Color.ink.opacity(0.07)).frame(height: 1).offset(y: 30 + CGFloat($0) * hour) }
                ForEach(Self.events, id: \.day) { event in
                    Text(event.3).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).padding(8)
                        .frame(width: width - 6, height: event.hours * hour, alignment: .topLeading)
                        .background(Color(rgb: event.4), in: .rect(cornerRadius: 7)).offset(x: 15 + CGFloat(event.day) * width, y: 30 + event.from * hour)
                }
            }
        }
    }
}

/// A path from the station to a hut above a lake
private struct TrailMap: View {
    private static let path = [(0.12, 0.90), (0.20, 0.74), (0.36, 0.68), (0.42, 0.52), (0.58, 0.47), (0.63, 0.30), (0.80, 0.20)]

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Color(light: 0xDDEBCB, dark: 0x22332A)
                ForEach(1 ..< 9, id: \.self) { height in // The higher, the closer to the top
                    let part = 1.5 - 0.16 * Double(height)
                    Ellipse().stroke(Color(light: 0xA9BC8B, dark: 0x456350), lineWidth: 1).frame(width: size.width * part * 0.9, height: size.height * part * 0.7)
                        .rotationEffect(.degrees(-14)).position(x: size.width * 0.82, y: size.height * 0.16)
                }
                Ellipse().fill(Color(light: 0x8CC8EE, dark: 0x235C8C)).frame(width: size.width * 0.42, height: size.height * 0.2).rotationEffect(.degrees(-18))
                    .position(x: size.width * 0.72, y: size.height * 0.72)
                Path { path in
                    for (index, point) in Self.path.enumerated() {
                        let point = CGPoint(x: point.0 * size.width, y: point.1 * size.height)
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
                .stroke(Color(light: 0xE0483E, dark: 0xFF6F61), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round, dash: [9, 8]))
                place("tram.fill", "Station", at: Self.path[0], in: size)
                place("house.fill", "Hut", at: Self.path[Self.path.count - 1], in: size)
            }
        }
    }

    private func place(_ symbol: String, _ name: String, at point: (Double, Double), in size: CGSize) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(name)
        }
        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 10).frame(height: 28).background(Color(light: 0x2F5D3A, dark: 0x3D7A50), in: .capsule)
        .position(x: point.0 * size.width + 24, y: point.1 * size.height)
    }
}

private struct PhotoGrid: View {
    private static let photos: [([UInt32], [UInt32])] = [
        ([0xFFB36B, 0xFFE3B0], [0xC96A5A, 0x8C4560, 0x4E2C4F]), ([0x6DC7FF, 0xD9F2FF], [0x7DB58A, 0x4C8A63, 0x2A5B44]), ([0x28336B, 0x8B6FC0], [0x4B4C8C, 0x2F3168, 0x191B41]),
        ([0x9ADBE8, 0xF4FBFF], [0xB9D3DF, 0x86ABC0, 0x54809B]), ([0xFF8C8C, 0xFFD6A8], [0xA8577E, 0x6D3A6B, 0x3A2350]), ([0x77D0B0, 0xE9F9DC], [0x5FA672, 0x3B7F58, 0x1F5140]),
    ]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(0 ..< 12, id: \.self) { index in
                let photo = Self.photos[index % Self.photos.count]
                Landscape(sky: photo.0, hills: photo.1).aspectRatio(1.3, contentMode: .fit).clipShape(.rect(cornerRadius: 5))
            }
        }
        .padding(.horizontal, 10)
    }
}

private struct Paper: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("The hut above the lake").font(.system(size: 23, weight: .bold, design: .serif))
            Landscape(sky: [0x9ADBE8, 0xF4FBFF], hills: [0xB9D3DF, 0x86ABC0, 0x54809B]).frame(height: 150)
            Text("From the station the path follows the river for an hour. Behind the old bridge it turns left and climbs through the forest, and where the trees end one sees the lake for the first time.\n\nThe hut is open from June to October. There is soup at noon, and on clear evenings somebody always plays the accordion.")
                .font(.system(size: 15, design: .serif)).lineSpacing(5)
        }
        .foregroundStyle(Color.ink.opacity(0.82)).padding(26).frame(maxWidth: 560, maxHeight: .infinity, alignment: .topLeading).background(Color(light: 0xFFFFFF, dark: 0x303137)).shadow(color: .black.opacity(0.14), radius: 6, y: 2)
        .padding(.horizontal, 20).padding(.top, 6).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(light: 0xE4E5EA, dark: 0x18191C))
    }
}

extension Color {
    /// Of what is written on a window
    fileprivate static let ink = Color(light: 0x000000, dark: 0xFFFFFF)

    /// The one of the appearance that it's drawn in
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { NSColor(Color(rgb: $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)) })
    }

    init(rgb: UInt32) {
        self.init(.sRGB, red: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }
}
