import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// 各尺寸独立绘制, 避免小图标缩放发虚.
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [r,g,b,a])!
}
func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
}

func icon(_ size: Int, _ scale: Int) {
    let pixels = size * scale
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                      space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let factor = CGFloat(pixels) / 1024
    c.scaleBy(x: factor, y: factor)
    func gradient(_ path: CGPath, _ top: CGColor, _ bottom: CGColor) {
        let bounds = path.boundingBox
        c.saveGState()
        c.addPath(path)
        c.clip()
        let shade = CGGradient(colorsSpace: rgb, colors: [top,bottom] as CFArray, locations: [0,1])!
        c.drawLinearGradient(shade, start: CGPoint(x: bounds.midX - 80, y: bounds.maxY),
                             end: CGPoint(x: bounds.midX + 80, y: bounds.minY),
                             options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    let tile = rounded(100, 100, 824, 824, 194)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12 * factor), blur: 24 * factor, color: color(0,0.1,0.3,0.3))
    c.addPath(tile)
    c.setFillColor(color(0.08,0.39,1))
    c.fillPath()
    c.restoreGState()
    gradient(tile, color(0.21,0.63,1), color(0.075,0.18,0.72))
    func fill(_ path: CGPath, _ ink: CGColor) {
        c.setFillColor(ink)
        c.addPath(path)
        c.fillPath()
    }
    func shadow() {
        c.setShadow(offset: CGSize(width: 0, height: -11 * factor), blur: 15 * factor, color: color(0.02,0.04,0.21,0.3))
    }
    let rim = rounded(209, 296, 606, 255, 65)
    c.saveGState()
    shadow()
    fill(rim, color(0.72, 0.29, 0.04))
    c.restoreGState()
    fill(rounded(222, 322, 580, 215, 52), color(0.45,0.19,0.035))
    c.saveGState()
    c.translateBy(x: 430, y: 460)
    c.rotate(by: 0.37)
    shadow()
    gradient(rounded(-34, -90, 68, 325, 19), color(0.94,0.97,1), color(0.6,0.71,0.86))
    gradient(rounded(-75, 100, 150, 228, 67), color(1,0.49,0.34), color(0.88,0.14,0.06))
    fill(rounded(-91, 86, 182, 44, 22), color(1,0.42,0.24))
    c.setShadow(offset: .zero, blur: 0, color: nil)
    fill(rounded(-37, 161, 19, 119, 10), color(1,0.92,0.86,0.52))
    c.restoreGState()
    c.saveGState()
    c.translateBy(x: 548, y: 420)
    c.rotate(by: -0.39)
    let wrench = CGMutablePath()
    wrench.move(to: .init(x: -51, y: -50))
    wrench.addLine(to: .init(x: -51, y: 204))
    wrench.addCurve(to: .init(x: -68, y: 395), control1: .init(x: -135, y: 240), control2: .init(x: -137, y: 354))
    wrench.addQuadCurve(to: .init(x: -52, y: 387), control: .init(x: -52, y: 404))
    wrench.addLine(to: .init(x: -52, y: 300))
    wrench.addLine(to: .init(x: 0, y: 270))
    wrench.addLine(to: .init(x: 52, y: 300))
    wrench.addLine(to: .init(x: 52, y: 387))
    wrench.addQuadCurve(to: .init(x: 68, y: 395), control: .init(x: 52, y: 404))
    wrench.addCurve(to: .init(x: 51, y: 204), control1: .init(x: 137, y: 354), control2: .init(x: 135, y: 240))
    wrench.addLine(to: .init(x: 51, y: -50))
    wrench.closeSubpath()
    shadow()
    fill(wrench, color(0.78,0.87,1))
    c.setShadow(offset: .zero, blur: 0, color: nil)
    gradient(wrench, color(1,1,1), color(0.54,0.69,0.9))
    fill(rounded(-24, 20, 48, 164, 23), color(0.41,0.56,0.8,0.5))
    c.restoreGState()
    let box = rounded(207, 223, 610, 284, 79)
    c.saveGState()
    shadow()
    fill(box,color(0.71,0.27,0.025))
    c.restoreGState()
    gradient(box, color(1,0.79,0.24), color(0.99,0.46,0.035))
    gradient(rounded(192, 422, 640, 94, 34), color(1,0.92,0.48), color(1,0.70,0.10))
    fill(rounded(450, 352, 124, 133, 25), color(0.75,0.32,0,0.59))
    gradient(rounded(455, 361, 114, 124, 22), color(1,1,1), color(0.83,0.89,0.98))
    fill(rounded(482, 391, 60, 24, 10), color(0.19,0.28,0.45))
    let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
    let url = folder.appendingPathComponent(name)
    let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(file, c.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(file))
}
for size in [16,32,128,256,512] { icon(size, 1); icon(size, 2) }

// ICNS 块头采用包含自身长度的大端数.
func block(_ code: String, _ bytes: Data) -> Data {
    var length = UInt32(bytes.count + 8).bigEndian
    return Data(code.utf8) + withUnsafeBytes(of: &length) { Data($0) } + bytes
}
var icons = Data()
for (i, size) in [16,32,128,256,512].enumerated() {
    for (suffix, type) in [("", ["icp4","icp5","ic07","ic08","ic09"][i]),
                            ("@2x", ["ic11","ic12","ic13","ic14","ic10"][i])] {
        let url = folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        icons.append(try block(type, Data(contentsOf: url)))
    }
}
try block("icns", icons).write(to: folder.deletingLastPathComponent().appendingPathComponent("MacWTFix.icns"))
