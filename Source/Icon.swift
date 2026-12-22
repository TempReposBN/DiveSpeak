import CoreGraphics
import Foundation
import ImageIO

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ rgb: Int, _ opacity: CGFloat = 1) -> CGColor {
    let channels = [16, 8, 0].map { CGFloat((rgb >> $0) & 255) / 255 }
    return CGColor(colorSpace: space, components: channels + [opacity])!
}

func drawIcon(_ pixels: Int) -> CGImage {
    let canvas = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                           bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    canvas.scaleBy(x: scale, y: scale)

    func fill(_ path: CGPath, _ colors: [CGColor], from start: CGPoint, to end: CGPoint) {
        let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
        canvas.saveGState()
        canvas.addPath(path)
        canvas.clip()
        canvas.drawLinearGradient(gradient, start: start, end: end,
                                  options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        canvas.restoreGState()
    }

    func shadow(_ path: CGPath, _ tint: CGColor, drop: CGFloat, blur: CGFloat) {
        canvas.saveGState()
        canvas.setShadow(offset: CGSize(width: 0, height: -drop * scale), blur: blur * scale, color: tint)
        canvas.addPath(path)
        canvas.setFillColor(color(0x4538BC))
        canvas.fillPath()
        canvas.restoreGState()
    }

    // Smooth corners, leaving the standard macOS icon margin around the tile.
    let tile = CGMutablePath()
    tile.move(to: CGPoint(x: 382, y: 100))
    tile.addLine(to: CGPoint(x: 642, y: 100))
    tile.addCurve(to: CGPoint(x: 924, y: 382), control1: CGPoint(x: 860, y: 100), control2: CGPoint(x: 924, y: 164))
    tile.addLine(to: CGPoint(x: 924, y: 642))
    tile.addCurve(to: CGPoint(x: 642, y: 924), control1: CGPoint(x: 924, y: 860), control2: CGPoint(x: 860, y: 924))
    tile.addLine(to: CGPoint(x: 382, y: 924))
    tile.addCurve(to: CGPoint(x: 100, y: 642), control1: CGPoint(x: 164, y: 924), control2: CGPoint(x: 100, y: 860))
    tile.addLine(to: CGPoint(x: 100, y: 382))
    tile.addCurve(to: CGPoint(x: 382, y: 100), control1: CGPoint(x: 100, y: 164), control2: CGPoint(x: 164, y: 100))
    tile.closeSubpath()
    shadow(tile, color(0x121036, 0.28), drop: 13, blur: 28)
    fill(tile, [color(0x9180FF), color(0x5150E5), color(0x14399D)],
         from: CGPoint(x: 294, y: 924), to: CGPoint(x: 730, y: 100))
    canvas.saveGState()
    canvas.addPath(tile)
    canvas.clip()
    canvas.addPath(tile)
    canvas.setStrokeColor(color(0xFFFFFF, 0.19))
    canvas.setLineWidth(10)
    canvas.strokePath()
    canvas.restoreGState()

    let bubble = CGMutablePath()
    bubble.move(to: CGPoint(x: 512, y: 784))
    bubble.addCurve(to: CGPoint(x: 808, y: 538), control1: CGPoint(x: 694, y: 784), control2: CGPoint(x: 808, y: 696))
    bubble.addCurve(to: CGPoint(x: 512, y: 292), control1: CGPoint(x: 808, y: 380), control2: CGPoint(x: 694, y: 292))
    bubble.addQuadCurve(to: CGPoint(x: 459, y: 295), control: CGPoint(x: 485, y: 292))
    bubble.addLine(to: CGPoint(x: 333, y: 223))
    bubble.addQuadCurve(to: CGPoint(x: 307, y: 246), control: CGPoint(x: 297, y: 205))
    bubble.addLine(to: CGPoint(x: 333, y: 337))
    bubble.addCurve(to: CGPoint(x: 216, y: 538), control1: CGPoint(x: 259, y: 378), control2: CGPoint(x: 216, y: 447))
    bubble.addCurve(to: CGPoint(x: 512, y: 784), control1: CGPoint(x: 216, y: 696), control2: CGPoint(x: 330, y: 784))
    bubble.closeSubpath()
    shadow(bubble, color(0x101554, 0.4), drop: 16, blur: 30)
    fill(bubble, [color(0xFFFEF9), color(0xF1F3FF)],
         from: CGPoint(x: 512, y: 760), to: CGPoint(x: 512, y: 215))

    let wave = CGMutablePath()
    let width: CGFloat = pixels <= 32 ? 62 : 54
    for (index, height) in ([95, 196, 300, 162, 85] as [CGFloat]).enumerated() {
        let center = 512 + CGFloat(index - 2) * 86
        wave.addRoundedRect(in: CGRect(x: center - width / 2, y: 538 - height / 2, width: width, height: height),
                            cornerWidth: width / 2, cornerHeight: width / 2)
    }
    fill(wave, [color(0x7056EB), color(0x273AB8)],
         from: CGPoint(x: 433, y: 680), to: CGPoint(x: 591, y: 396))
    return canvas.makeImage()!
}

// Each ICNS entry starts with a four-byte type and a size including its header.
func chunk(_ type: String, _ data: Data) -> Data {
    let size = UInt32(data.count + 8).bigEndian
    return Data(type.utf8) + withUnsafeBytes(of: size) { Data($0) } + data
}

guard CommandLine.arguments.count == 2 else { fatalError("Pass an output .icns path") }
let output = URL(fileURLWithPath: CommandLine.arguments[1])
var entries = Data()
for (size, standard, retina) in [(16, "icp4", "ic11"), (32, "icp5", "ic12"),
                                (128, "ic07", "ic13"), (256, "ic08", "ic14"), (512, "ic09", "ic10")] {
    for (type, pixels) in [(standard, size), (retina, size * 2)] {
        let png = NSMutableData()
        let destination = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, drawIcon(pixels), nil)
        guard CGImageDestinationFinalize(destination) else { fatalError("Could not encode \(type)") }
        entries.append(chunk(type, png as Data))
    }
}
try chunk("icns", entries).write(to: output, options: .atomic)
