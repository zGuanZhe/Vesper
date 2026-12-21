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

// Deep luminous glass backdrop gradient
ctx.saveGState()
ctx.addPath(cardPath)
ctx.clip()

let bgColors = [
    CGColor(red: 0.08, green: 0.14, blue: 0.28, alpha: 1.0),
    CGColor(red: 0.14, green: 0.30, blue: 0.58, alpha: 1.0),
    CGColor(red: 0.22, green: 0.58, blue: 0.86, alpha: 1.0)
] as CFArray
let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.52, 1.0])!
ctx.drawLinearGradient(bgGrad, start: CGPoint(x: cardRect.minX, y: cardRect.minY), end: CGPoint(x: cardRect.maxX, y: cardRect.maxY), options: [])

// Soft refracted optical bloom blobs
func drawRadialGlow(center: CGPoint, radius: CGFloat, color: CGColor) {
    let grad = CGGradient(
        colorsSpace: colorSpace,
        colors: [color, CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
}

drawRadialGlow(center: CGPoint(x: 330, y: 740), radius: 340, color: CGColor(red: 0.55, green: 0.86, blue: 1.0, alpha: 0.55))
drawRadialGlow(center: CGPoint(x: 720, y: 310), radius: 320, color: CGColor(red: 0.56, green: 0.45, blue: 0.98, alpha: 0.45))
drawRadialGlow(center: CGPoint(x: 512, y: 520), radius: 260, color: CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.22))

// Central four-point optical glint star (translucent glass prism)
let cx: CGFloat = 512
let cy: CGFloat = 512
let outerR: CGFloat = 250
let innerR: CGFloat = 68

let star = CGMutablePath()
star.move(to: CGPoint(x: cx, y: cy + outerR))
star.addQuadCurve(to: CGPoint(x: cx + outerR, y: cy), control: CGPoint(x: cx + innerR, y: cy + innerR))
star.addQuadCurve(to: CGPoint(x: cx, y: cy - outerR), control: CGPoint(x: cx + innerR, y: cy - innerR))
star.addQuadCurve(to: CGPoint(x: cx - outerR, y: cy), control: CGPoint(x: cx - innerR, y: cy - innerR))
star.addQuadCurve(to: CGPoint(x: cx, y: cy + outerR), control: CGPoint(x: cx - innerR, y: cy + innerR))
star.closeSubpath()

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: CGColor(red: 0.05, green: 0.16, blue: 0.36, alpha: 0.45))
ctx.addPath(star)
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.94))
ctx.fillPath()
ctx.restoreGState()

// Secondary miniature glint dot
let sx: CGFloat = 710
let sy: CGFloat = 710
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
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
ctx.fillPath()

// Specular top bevel along the glass card edge
ctx.addPath(cardPath)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.42))
ctx.setLineWidth(6)
ctx.strokePath()
ctx.restoreGState()

guard let cgImage = ctx.makeImage() else { fatalError("Failed to make CGImage") }
let rep = NSBitmapImageRep(cgImage: cgImage)
guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("Failed to encode PNG") }

let outURL = URL(fileURLWithPath: CommandLine.arguments[1])
try png.write(to: outURL)
print("Wrote \(outURL.path)")
