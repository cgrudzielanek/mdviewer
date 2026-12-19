import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ rgb: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

func polygon(_ vertices: [CGPoint]) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: vertices)
    path.closeSubpath()
    return path
}

func fill(_ context: CGContext, _ path: CGPath, _ pigment: CGColor) {
    context.addPath(path)
    context.setFillColor(pigment)
    context.fillPath()
}

func gradient(_ context: CGContext, _ path: CGPath, _ pigments: [CGColor], stops: [CGFloat],
              from start: CGPoint, to end: CGPoint) {
    let ramp = CGGradient(colorsSpace: colorSpace, colors: pigments as CFArray, locations: stops)!
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.drawLinearGradient(ramp, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()
}

func stroke(_ context: CGContext, _ path: CGPath, _ pigment: CGColor, width: CGFloat) {
    context.addPath(path)
    context.setStrokeColor(pigment)
    context.setLineWidth(width)
    context.strokePath()
}

func bodyPath() -> CGPath {
    let path = CGMutablePath()
    path.move(to: point(330, 100))
    path.addLine(to: point(694, 100))
    path.addCurve(to: point(924, 330), control1: point(848, 100), control2: point(924, 176))
    path.addLine(to: point(924, 694))
    path.addCurve(to: point(694, 924), control1: point(924, 848), control2: point(848, 924))
    path.addLine(to: point(330, 924))
    path.addCurve(to: point(100, 694), control1: point(176, 924), control2: point(100, 848))
    path.addLine(to: point(100, 330))
    path.addCurve(to: point(330, 100), control1: point(100, 176), control2: point(176, 100))
    path.closeSubpath()
    return path
}

struct Page {
    let left: CGFloat
    let top: CGFloat
    let right: CGFloat
    let bottom: CGFloat
    let fold: CGFloat
    let radius: CGFloat

    var path: CGPath {
        let shoulder = right - fold
        let crease = top + fold
        let path = CGMutablePath()
        path.move(to: point(left + radius, top))
        path.addLine(to: point(shoulder, top))
        path.addLine(to: point(right, crease))
        path.addLine(to: point(right, bottom - radius))
        path.addQuadCurve(to: point(right - radius, bottom), control: point(right, bottom))
        path.addLine(to: point(left + radius, bottom))
        path.addQuadCurve(to: point(left, bottom - radius), control: point(left, bottom))
        path.addLine(to: point(left, top + radius))
        path.addQuadCurve(to: point(left + radius, top), control: point(left, top))
        path.closeSubpath()
        return path
    }

    var foldedCorner: CGPath {
        let shoulder = right - fold
        let crease = top + fold
        let path = CGMutablePath()
        path.move(to: point(shoulder, top))
        path.addLine(to: point(right, crease))
        path.addLine(to: point(shoulder + radius * 0.54, crease))
        path.addQuadCurve(to: point(shoulder, crease - radius * 0.54), control: point(shoulder, crease))
        path.closeSubpath()
        return path
    }
}

func fullMark() -> CGPath {
    let mark = CGMutablePath()
    mark.addPath(polygon([
        point(283, 444), point(345, 444), point(411, 524), point(477, 444),
        point(539, 444), point(539, 649), point(478, 649), point(478, 537),
        point(411, 615), point(344, 537), point(344, 649), point(283, 649)
    ]))
    mark.addPath(polygon([
        point(634, 444), point(698, 444), point(698, 548), point(756, 548),
        point(666, 655), point(576, 548), point(634, 548)
    ]))
    return mark
}

func smallMark(size: Int) -> CGPath {
    let mark = CGMutablePath()
    let designPixel: CGFloat = 64
    func pixel(_ x: CGFloat, _ y: CGFloat) -> CGPoint { point(x * designPixel, y * designPixel) }
    if size == 16 {
        mark.addPath(polygon([
            pixel(4, 7), pixel(5.08, 7), pixel(6.5, 8.28), pixel(7.92, 7), pixel(9, 7),
            pixel(9, 11), pixel(8, 11), pixel(8, 8.60), pixel(6.5, 9.87),
            pixel(5, 8.60), pixel(5, 11), pixel(4, 11)
        ]))
        mark.addPath(polygon([
            pixel(10, 7), pixel(11, 7), pixel(11, 9), pixel(11.95, 9),
            pixel(10.5, 11.45), pixel(9.05, 9), pixel(10, 9)
        ]))
        return mark
    }
    mark.addPath(polygon([
        pixel(4, 7), pixel(5, 7), pixel(6, 8.25), pixel(7, 7), pixel(8, 7),
        pixel(8, 11), pixel(7, 11), pixel(7, 8.7), pixel(6, 10),
        pixel(5, 8.7), pixel(5, 11), pixel(4, 11)
    ]))
    mark.addPath(polygon([
        pixel(10, 7), pixel(11, 7), pixel(11, 9), pixel(12.1, 9),
        pixel(10.5, 11.1), pixel(8.9, 9), pixel(10, 9)
    ]))
    return mark
}

func draw(size: Int) -> CGImage {
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size) / 1024
    context.translateBy(x: 0, y: CGFloat(size))
    context.scaleBy(x: scale, y: -scale)
    let compact = size <= 32
    let body = bodyPath()

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -21 * scale), blur: 31 * scale,
                      color: color(0x15153B, alpha: 0.47))
    fill(context, body, color(0x354991))
    context.restoreGState()

    gradient(context, body, [color(0x7DADEC), color(0x536FD2), color(0x333981)],
             stops: [0, 0.52, 1], from: point(216, 104), to: point(755, 923))

    if !compact {
        context.saveGState()
        context.addPath(body)
        context.clip()
        stroke(context, body, color(0x212653, alpha: 0.25), width: 3)
        let topRim = CGMutablePath()
        topRim.move(to: point(126, 267))
        topRim.addCurve(to: point(330, 108), control1: point(154, 161), control2: point(235, 108))
        topRim.addLine(to: point(694, 108))
        topRim.addCurve(to: point(892, 248), control1: point(783, 108), control2: point(866, 155))
        context.setLineCap(.round)
        stroke(context, topRim, color(0xE9F4FF, alpha: 0.31), width: 2.5)
        context.restoreGState()
    }

    let page = compact
        ? Page(left: 205, top: 192, right: 819, bottom: 814, fold: 131, radius: 40)
        : Page(left: 230, top: 197, right: 794, bottom: 810, fold: 144, radius: 36)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -13 * scale), blur: 19 * scale,
                      color: color(0x151948, alpha: 0.39))
    fill(context, page.path, color(0xEBF0FC))
    context.restoreGState()

    gradient(context, page.path, [color(0xFFFFFF), color(0xEDF3FF), color(0xCCD9F6)],
             stops: [0, 0.54, 1], from: point(325, 225), to: point(691, 877))
    gradient(context, page.foldedCorner, [color(0xDCE8FF), color(0xACC3EE)],
             stops: [0, 1], from: point(682, 236), to: point(726, 353))
    if !compact {
        stroke(context, page.path, color(0xF9FCFF, alpha: 0.72), width: 2)
    }

    let mark = compact ? smallMark(size: size) : fullMark()
    gradient(context, mark, [color(0x313977), color(0x4857A7)],
             stops: [0, 1], from: point(347, 445), to: point(700, 677))

    return context.makeImage()!
}

func write(_ image: CGImage, to url: URL, dpi: Int = 72) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    let properties = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary
    CGImageDestinationAddImage(destination, image, properties)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

let directory = URL(fileURLWithPath: #filePath).standardizedFileURL.deletingLastPathComponent()
let iconset = directory.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
let images = Dictionary(uniqueKeysWithValues: [16, 32, 64, 128, 256, 512, 1024].map { ($0, draw(size: $0)) })
try write(images[1024]!, to: directory.appendingPathComponent("icon-1024.png"))
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let filename = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try write(images[size * scale]!, to: iconset.appendingPathComponent(filename), dpi: 72 * scale)
    }
}

let icns = directory.appendingPathComponent("AppIcon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
try iconutil.run()
iconutil.waitUntilExit()
if iconutil.terminationStatus != 0 {
    // Do not hand-pack the .icns: wrapping the 16 and 32 px PNGs as icp4/icp5 chunks renders as noise on macOS.
    // iconutil writes the small sizes as ic04/ic05 ARGB, which is what the system expects.
    fatalError("iconutil failed (exit \(iconutil.terminationStatus)); run this script outside a restricted sandbox")
}
