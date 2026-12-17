// アプリアイコンを生成するスクリプト（濃い紺の地に、光る線で描いた紙）
//   swift make_icon.swift               … Mac 用（build/AppIcon.iconset）
//   swift make_icon.swift --win フォルダ … Windows 用（16.png〜512.png。windows/scripts/make-ico.js に渡す）
import AppKit

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a) }
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func grad(_ colors: [CGColor], _ locs: [CGFloat]) -> CGGradient { CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locs)! }

/// 右上の角を折った紙の形（左下が原点）
func sheet(_ r: CGRect, fold: CGFloat, radius: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: r.minX + radius, y: r.minY))
    p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: radius)
    p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - fold))
    p.addLine(to: CGPoint(x: r.maxX - fold, y: r.maxY))
    p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: radius)
    p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: radius)
    p.closeSubpath()
    return p
}

/// pad：まわりの余白（Mac は 0.1、Windows は枠いっぱいに近い 0.03）
func draw(_ px: Int, pad: CGFloat) -> Data? {
    let s = CGFloat(px)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    // 余白 0.1 の絵として描き、pad に合わせて中心から拡大する
    let k = (1 - 2 * pad) / 0.8
    c.translateBy(x: s / 2, y: s / 2); c.scaleBy(x: k, y: k); c.translateBy(x: -s / 2, y: -s / 2)
    let small = px <= 32   // 小さい大きさは線を太くして、細かい線を減らす
    let box = CGRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let bg = CGPath(roundedRect: box, cornerWidth: s * 0.18, cornerHeight: s * 0.18, transform: nil)
    let cyan = rgb(0, 229, 255), magenta = rgb(255, 46, 147), violet = rgb(124, 77, 255)

    // 地：濃い紺に、紫と水色のほのかな光
    c.saveGState(); c.addPath(bg); c.clip()
    c.drawLinearGradient(grad([rgb(16, 20, 44), rgb(5, 6, 16)], [0, 1]), start: CGPoint(x: 0, y: box.maxY), end: CGPoint(x: 0, y: box.minY), options: [])
    c.drawRadialGradient(grad([rgb(124, 77, 255, 0.45), rgb(124, 77, 255, 0)], [0, 1]), startCenter: CGPoint(x: s * 0.3, y: s * 0.78), startRadius: 0,
                         endCenter: CGPoint(x: s * 0.3, y: s * 0.78), endRadius: s * 0.55, options: [])
    c.drawRadialGradient(grad([rgb(0, 229, 255, 0.30), rgb(0, 229, 255, 0)], [0, 1]), startCenter: CGPoint(x: s * 0.78, y: s * 0.2), startRadius: 0,
                         endCenter: CGPoint(x: s * 0.78, y: s * 0.2), endRadius: s * 0.5, options: [])
    c.restoreGState()

    // 紙：光のにじみ → 水色から紫・ピンクへ変わる線
    let r = CGRect(x: s * 0.31, y: s * 0.24, width: s * 0.38, height: s * 0.52)
    let fold = s * 0.11
    let path = sheet(r, fold: fold, radius: s * 0.035)
    let lw = s * (small ? 0.055 : 0.034)
    for blur in [s * 0.07, s * 0.025] {
        c.saveGState(); c.setShadow(offset: .zero, blur: blur * k, color: rgb(0, 229, 255, 0.9))
        c.addPath(path); c.setStrokeColor(rgb(0, 229, 255, 0.55)); c.setLineWidth(lw); c.setLineJoin(.round); c.strokePath(); c.restoreGState()
    }
    c.saveGState(); c.addPath(path); c.setLineWidth(lw); c.setLineJoin(.round); c.replacePathWithStrokedPath(); c.clip()
    c.drawLinearGradient(grad([cyan, violet, magenta], [0, 0.55, 1]), start: CGPoint(x: r.minX, y: r.maxY), end: CGPoint(x: r.maxX, y: r.minY),
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.restoreGState()
    // 折り目
    c.saveGState(); c.setStrokeColor(rgb(255, 255, 255, 0.85)); c.setLineWidth(lw * 0.55); c.setLineJoin(.round)
    c.move(to: CGPoint(x: r.maxX - fold, y: r.maxY)); c.addLine(to: CGPoint(x: r.maxX - fold, y: r.maxY - fold)); c.addLine(to: CGPoint(x: r.maxX, y: r.maxY - fold))
    c.strokePath(); c.restoreGState()
    // 文字の行（短い光の線）。小さい大きさは 2 本だけ
    let rows: [(CGFloat, CGFloat, CGFloat)] = small ? [(0.24, 0.22, 0.92), (0.36, 0.14, 0.92)] : [(0.2, 0.2, 0.92), (0.285, 0.26, 0.92), (0.37, 0.15, 0.55)]
    for (dy, w, alpha) in rows {
        let y = r.maxY - s * dy
        c.saveGState(); c.setShadow(offset: .zero, blur: s * 0.02 * k, color: rgb(255, 255, 255, 0.6))
        c.setStrokeColor(rgb(255, 255, 255, alpha)); c.setLineWidth(lw * (small ? 0.8 : 0.6)); c.setLineCap(.round)
        c.move(to: CGPoint(x: r.minX + s * 0.06, y: y)); c.addLine(to: CGPoint(x: r.minX + s * (0.06 + w), y: y)); c.strokePath(); c.restoreGState()
    }
    // 縁の細い光
    c.saveGState(); c.addPath(CGPath(roundedRect: box.insetBy(dx: s * 0.004, dy: s * 0.004), cornerWidth: s * 0.176, cornerHeight: s * 0.176, transform: nil))
    c.setStrokeColor(rgb(255, 255, 255, 0.16)); c.setLineWidth(max(1 / k, s * 0.006)); c.strokePath(); c.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let args = CommandLine.arguments
if args.count >= 3, args[1] == "--win" {
    let dir = URL(fileURLWithPath: args[2])
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for px in [16, 24, 32, 48, 64, 128, 256, 512] { try? draw(px, pad: 0.03)?.write(to: dir.appendingPathComponent("\(px).png")) }
} else {
    let set = URL(fileURLWithPath: "build/AppIcon.iconset")
    try? FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    for px in [16, 32, 64, 128, 256, 512, 1024] {
        if px <= 512 { try? draw(px, pad: 0.1)?.write(to: set.appendingPathComponent("icon_\(px)x\(px).png")) }
        if px >= 32 { try? draw(px, pad: 0.1)?.write(to: set.appendingPathComponent("icon_\(px / 2)x\(px / 2)@2x.png")) }
    }
}
