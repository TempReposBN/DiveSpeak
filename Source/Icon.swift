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
        canvas.setFillColor(color(0x456C90))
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
    shadow(tile, color(0x101E3D, 0.24), drop: 10, blur: 21)
    fill(tile, [color(0xF9FCFF), color(0xE8F2FB), color(0xD0DEED)],
         from: CGPoint(x: 366, y: 924), to: CGPoint(x: 560, y: 100))

    func rim(_ path: CGPath, _ tint: CGColor, width: CGFloat) {
        canvas.saveGState()
        canvas.addPath(path)
        canvas.clip()
        canvas.addPath(path)
        canvas.setStrokeColor(tint)
        canvas.setLineWidth(width * 2)
        canvas.setLineJoin(.round)
        canvas.strokePath()
        canvas.restoreGState()
    }
    rim(tile, color(0xFFFFFF, 0.8), width: 10)

    // One continuous cloud silhouette. The high crown leaves room for the
    // tallest part of the waveform, even when rendered as a Finder thumbnail.
    let cloud = CGMutablePath()
    cloud.move(to: CGPoint(x: 340, y: 694))
    cloud.addCurve(to: CGPoint(x: 645, y: 722), control1: CGPoint(x: 391, y: 856), control2: CGPoint(x: 567, y: 859))
    cloud.addCurve(to: CGPoint(x: 790, y: 546), control1: CGPoint(x: 745, y: 746), control2: CGPoint(x: 822, y: 646))
    cloud.addCurve(to: CGPoint(x: 730, y: 304), control1: CGPoint(x: 918, y: 467), control2: CGPoint(x: 855, y: 296))
    cloud.addCurve(to: CGPoint(x: 477, y: 243), control1: CGPoint(x: 685, y: 200), control2: CGPoint(x: 565, y: 178))
    cloud.addCurve(to: CGPoint(x: 255, y: 346), control1: CGPoint(x: 379, y: 185), control2: CGPoint(x: 264, y: 244))
    cloud.addCurve(to: CGPoint(x: 218, y: 570), control1: CGPoint(x: 151, y: 379), control2: CGPoint(x: 129, y: 509))
    cloud.addCurve(to: CGPoint(x: 340, y: 694), control1: CGPoint(x: 208, y: 644), control2: CGPoint(x: 266, y: 705))
    cloud.closeSubpath()
    shadow(cloud, color(0x1258A5, 0.24), drop: 14, blur: 24)
    fill(cloud, [color(0x99E7FB), color(0x5BCCF6), color(0x2567E7)],
         from: CGPoint(x: 427, y: 800), to: CGPoint(x: 590, y: 185))

    if pixels >= 64 {
        // A soft, translucent edge around the blue glass.
        for i in stride(from: 64, through: 8, by: -4) {
            rim(cloud, color(0xEDFCFF, 0.035 + 0.16 * pow(1 - CGFloat(i) / 64, 2)), width: CGFloat(i))
        }
        rim(cloud, color(0xFFFFFF, 0.7), width: 12)
        rim(cloud, color(0x3479BF, 0.7), width: 4)
    } else {
        rim(cloud, color(0x1767BE, 0.45), width: 11)
    }

    // Keep the channels separate at 16 pt.
    let wave = CGMutablePath()
    let small = pixels <= 20
    let heights: [CGFloat] = small ? [128, 308, 192] : [112, 224, 330, 186, 100]
    let width: CGFloat = small ? 79 : 53
    let spacing: CGFloat = small ? 132 : 88
    for (index, height) in heights.enumerated() {
        let x = 512 + CGFloat(index - heights.count / 2) * spacing
        wave.addRoundedRect(in: CGRect(x: x - width / 2, y: 498 - height / 2, width: width, height: height),
                            cornerWidth: width / 2, cornerHeight: width / 2)
    }
    fill(wave, [color(0x004366), color(0x05154E)],
         from: CGPoint(x: 512, y: 666), to: CGPoint(x: 512, y: 330))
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
