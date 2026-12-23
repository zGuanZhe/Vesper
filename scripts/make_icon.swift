import AppKit
import CoreGraphics

let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { fatalError("Failed to create CGContext") }

// macOS squircle inset canvas (824x824 centered inside 1024x1024)
let inset: CGFloat = 100
let cardRect = CGRect(x: inset, y: inset, width: CGFloat(size) - inset * 2, height: CGFloat(size) - inset * 2)
let radius: CGFloat = 185
let cardPath = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

// Deep twilight-violet luminous glass backdrop gradient (Vesper)
ctx.saveGState()
ctx.addPath(cardPath)
ctx.clip()

let bgColors = [
    CGColor(red: 0.11, green: 0.06, blue: 0.24, alpha: 1.0),
    CGColor(red: 0.28, green: 0.14, blue: 0.54, alpha: 1.0),
    CGColor(red: 0.56, green: 0.36, blue: 0.92, alpha: 1.0)
] as CFArray
let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.50, 1.0])!
ctx.drawLinearGradient(bgGrad, start: CGPoint(x: cardRect.minX, y: cardRect.minY), end: CGPoint(x: cardRect.maxX, y: cardRect.maxY), options: [])

// Soft refracted amethyst & lavender optical bloom blobs
func drawRadialGlow(center: CGPoint, radius: CGFloat, color: CGColor) {
    let grad = CGGradient(
        colorsSpace: colorSpace,
        colors: [color, CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
}

drawRadialGlow(center: CGPoint(x: 320, y: 745), radius: 360, color: CGColor(red: 0.78, green: 0.62, blue: 1.0, alpha: 0.62))
drawRadialGlow(center: CGPoint(x: 730, y: 300), radius: 330, color: CGColor(red: 0.45, green: 0.24, blue: 0.88, alpha: 0.52))
drawRadialGlow(center: CGPoint(x: 512, y: 515), radius: 260, color: CGColor(red: 0.96, green: 0.92, blue: 1.0, alpha: 0.26))

// Central four-point twilight evening star (translucent silver-lilac glass prism)
let cx: CGFloat = 512
let cy: CGFloat = 512
let outerR: CGFloat = 252
let innerR: CGFloat = 66

let star = CGMutablePath()
star.move(to: CGPoint(x: cx, y: cy + outerR))
star.addQuadCurve(to: CGPoint(x: cx + outerR, y: cy), control: CGPoint(x: cx + innerR, y: cy + innerR))
star.addQuadCurve(to: CGPoint(x: cx, y: cy - outerR), control: CGPoint(x: cx + innerR, y: cy - innerR))
star.addQuadCurve(to: CGPoint(x: cx - outerR, y: cy), control: CGPoint(x: cx - innerR, y: cy - innerR))
star.addQuadCurve(to: CGPoint(x: cx, y: cy + outerR), control: CGPoint(x: cx - innerR, y: cy + innerR))
star.closeSubpath()

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 38, color: CGColor(red: 0.14, green: 0.05, blue: 0.34, alpha: 0.52))
ctx.addPath(star)
ctx.setFillColor(CGColor(red: 0.98, green: 0.96, blue: 1.0, alpha: 0.96))
ctx.fillPath()
ctx.restoreGState()

// Secondary miniature twilight star
let sx: CGFloat = 712
let sy: CGFloat = 712
let sOuter: CGFloat = 56
let sInner: CGFloat = 15
let smallStar = CGMutablePath()
smallStar.move(to: CGPoint(x: sx, y: sy + sOuter))
smallStar.addQuadCurve(to: CGPoint(x: sx + sOuter, y: sy), control: CGPoint(x: sx + sInner, y: sy + sInner))
smallStar.addQuadCurve(to: CGPoint(x: sx, y: sy - sOuter), control: CGPoint(x: sx + sInner, y: sy - sInner))
smallStar.addQuadCurve(to: CGPoint(x: sx - sOuter, y: sy), control: CGPoint(x: sx - sInner, y: sy - sInner))
smallStar.addQuadCurve(to: CGPoint(x: sx, y: sy + sOuter), control: CGPoint(x: sx - sInner, y: sy + sInner))
smallStar.closeSubpath()
ctx.addPath(smallStar)
ctx.setFillColor(CGColor(red: 0.95, green: 0.90, blue: 1.0, alpha: 0.88))
ctx.fillPath()

// Specular lavender bevel along the glass card edge
ctx.addPath(cardPath)
ctx.setStrokeColor(CGColor(red: 0.90, green: 0.80, blue: 1.0, alpha: 0.48))
ctx.setLineWidth(6)
ctx.strokePath()
ctx.restoreGState()

guard let cgImage = ctx.makeImage() else { fatalError("Failed to make CGImage") }
let rep = NSBitmapImageRep(cgImage: cgImage)
guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("Failed to encode PNG") }

let outURL = URL(fileURLWithPath: CommandLine.arguments[1])
try png.write(to: outURL)
print("Wrote \(outURL.path)")
