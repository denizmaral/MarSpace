import AppKit
import CoreGraphics

// Fold: the four faces of a workspace map form the MarSpace initial.
// All artwork coordinates are in the 1024-unit master, measured from the top left.
// Usage: swift script/app-icon/render.swift resources/Assets.xcassets/AppIcon.appiconset
// Writes icon_<size>.png for 16, 32, 64, 128, 256, 512, 1024 (the small sizes are simplified to stay legible)

func superellipse(in rect: CGRect, exponent n: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    let (cx, cy, a, b) = (rect.midX, rect.midY, rect.width / 2, rect.height / 2)
    let steps = 720
    for i in 0 ... steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let (c, s) = (cos(t), sin(t))
        let x = cx + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = cy + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        i == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
    }
    path.closeSubpath()
    return path
}

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let masterSize: CGFloat = 1024
let center = masterSize / 2
let foldWidth: CGFloat = 143
let leftFold = center - foldWidth
let rightFold = center + foldWidth

func mapOutline() -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 182, y: 768))
    path.addLine(to: CGPoint(x: 182, y: 323))
    path.addQuadCurve(to: CGPoint(x: 222, y: 264), control: CGPoint(x: 182, y: 280))
    path.addLine(to: CGPoint(x: 341, y: 213))
    path.addQuadCurve(to: CGPoint(x: 402, y: 224), control: CGPoint(x: 373, y: 199))
    path.addLine(to: CGPoint(x: center, y: 321))
    path.addLine(to: CGPoint(x: 622, y: 224))
    path.addQuadCurve(to: CGPoint(x: 683, y: 213), control: CGPoint(x: 651, y: 199))
    path.addLine(to: CGPoint(x: 802, y: 264))
    path.addQuadCurve(to: CGPoint(x: 842, y: 323), control: CGPoint(x: 842, y: 280))
    path.addLine(to: CGPoint(x: 842, y: 768))
    path.addQuadCurve(to: CGPoint(x: 800, y: 798), control: CGPoint(x: 842, y: 817))
    path.addLine(to: CGPoint(x: rightFold, y: 736))
    path.addLine(to: CGPoint(x: 546, y: 821))
    path.addQuadCurve(to: CGPoint(x: 478, y: 821), control: CGPoint(x: center, y: 848))
    path.addLine(to: CGPoint(x: leftFold, y: 736))
    path.addLine(to: CGPoint(x: 224, y: 798))
    path.addQuadCurve(to: CGPoint(x: 182, y: 768), control: CGPoint(x: 182, y: 817))
    path.closeSubpath()
    return path
}

func bitmap(_ side: Int) -> CGContext {
    CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func render(size: Int) -> CGImage {
    // Supersample the slanted edges at small sizes, at most up to the master resolution.
    let samples = size <= 128 ? 4 : size <= 512 ? 2 : 1
    let side = size * samples
    let scale = CGFloat(side) / masterSize
    let ctx = bitmap(side)
    ctx.translateBy(x: 0, y: CGFloat(side))
    ctx.scaleBy(x: scale, y: -scale)
    let small = size <= 32

    func clip(_ path: CGPath, draw: () -> Void) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        draw()
        ctx.restoreGState()
    }

    func gradient(_ colors: [CGColor], from start: CGPoint, to end: CGPoint) {
        let ramp = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
        ctx.drawLinearGradient(ramp, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    func shadow(_ path: CGPath, tint: CGColor, blur: CGFloat, drop: CGFloat) {
        if small { return }
        // Core Graphics measures bitmap shadows in device pixels.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -drop * scale), blur: blur * scale, color: tint)
        ctx.addPath(path)
        ctx.setFillColor(tint)
        ctx.fillPath()
        ctx.restoreGState()
    }

    func rim(_ path: CGPath, width: CGFloat, highlight: CGFloat) {
        if small { return }
        let bounds = path.boundingBoxOfPath
        let edge = path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
        clip(edge) {
            gradient([color(0xFFFFFF, highlight), color(0xFFFFFF, 0.1), color(0x0B1933, 0.19)],
                     from: CGPoint(x: bounds.midX, y: bounds.minY), to: CGPoint(x: bounds.midX, y: bounds.maxY))
        }
    }

    let body = superellipse(in: CGRect(x: 100, y: 100, width: 824, height: 824))
    let map = mapOutline()
    shadow(body, tint: color(0x030A20, 0.47), blur: 25, drop: 12)
    clip(body) {
        gradient([color(0x172052), color(0x101239), color(0x070C27)], from: CGPoint(x: 170, y: 240), to: CGPoint(x: 805, y: 918))
        let glow = CGGradient(colorsSpace: space, colors: [color(0x5957DD, 0.33), color(0x5957DD, 0.33 * 0.33), color(0x5957DD, 0)] as CFArray,
                              locations: [0, 0.52, 1])!
        let source = CGPoint(x: 514, y: 550)
        ctx.drawRadialGradient(glow, startCenter: source, startRadius: 0, endCenter: source, endRadius: 458, options: [])

        shadow(map, tint: color(0x010822, 0.69), blur: 28, drop: 20)
        clip(map) {
            // The first pigment underlies the map. Overlap adjacent faces by one unit to avoid seams.
            gradient([color(0x5DFFDC), color(0x07D3EE), color(0x1091E5)], from: CGPoint(x: 226, y: 265), to: CGPoint(x: 333, y: 767))
            func face(_ x: CGFloat, _ end: CGFloat, _ height: ClosedRange<CGFloat>, _ colors: [CGColor], from p: CGPoint, to q: CGPoint) {
                let rect = CGRect(x: x, y: height.lowerBound, width: end - x + 1, height: height.upperBound - height.lowerBound)
                clip(CGPath(rect: rect, transform: nil)) { gradient(colors, from: p, to: q) }
            }
            let inside: ClosedRange<CGFloat> = 149 ... 859
            face(leftFold, center, inside, [color(0x0B88D3), color(0x0D55C6), color(0x1729A4)],
                 from: CGPoint(x: leftFold - 1, y: 205), to: CGPoint(x: center, y: 836))
            face(center, rightFold, inside, [color(0x9CE8FF), color(0x55AFFF), color(0x306EF6)],
                 from: CGPoint(x: 630, y: 277), to: CGPoint(x: 510, y: 746))
            face(rightFold, 861, 150 ... 812, [color(0xFFFFFF), color(0xD2EBFF), color(0x9EB7F2)],
                 from: CGPoint(x: 820, y: 284), to: CGPoint(x: 663, y: 754))
            if !small {
                for x in [leftFold, center, rightFold] {
                    ctx.setFillColor(color(0xFFFFFF, x == center ? 0.12 : 0.35))
                    ctx.fill(CGRect(x: x - 2, y: 0, width: 4, height: masterSize))
                }
            }
            rim(map, width: 7, highlight: 0.47)
        }
        rim(body, width: 8, highlight: 0.38)
    }

    let image = ctx.makeImage()!
    if samples == 1 { return image }
    let reduced = bitmap(size)
    reduced.interpolationQuality = .high
    reduced.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    return reduced.makeImage()!
}

let output = URL(filePath: CommandLine.arguments[1])
for size in [16, 32, 64, 128, 256, 512, 1024] {
    let rep = NSBitmapImageRep(cgImage: render(size: size))
    try! rep.representation(using: .png, properties: [:])!.write(to: output.appending(path: "icon_\(size).png"))
}
print("rendered")
