// アプリアイコンを描いて Resources/AppIcon.icns を作る。
// 実行: swift scripts/make-icon.swift（プロジェクト直下で）
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!
}

/// 1024×1024の座標で描く。Macのアイコン規定どおり824pxの角丸四角に収める。
func draw(in c: CGContext) {
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let plateShape = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)

    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: color(0x000000, 0.4))
    c.addPath(plateShape)
    c.setFillColor(color(0x0B0E1F))
    c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(plateShape)
    c.clip()
    c.drawLinearGradient(gradient([color(0x23264F), color(0x0A0C1C)]),
                         start: CGPoint(x: 200, y: 924), end: CGPoint(x: 820, y: 100), options: [])
    // 左上からの淡い光
    c.drawRadialGradient(gradient([color(0x6C5CFF, 0.38), color(0x6C5CFF, 0)]),
                         startCenter: CGPoint(x: 250, y: 860), startRadius: 0,
                         endCenter: CGPoint(x: 250, y: 860), endRadius: 640, options: [])

    // 背景の本文。テキストエディタらしさを出す
    let lines: [(CGFloat, CGFloat)] = [(232, 560), (232, 480), (232, 300)]
    for (index, line) in lines.enumerated() {
        let rect = CGRect(x: line.0, y: 318 - CGFloat(index) * 58, width: line.1, height: 22)
        c.addPath(CGPath(roundedRect: rect, cornerWidth: 11, cornerHeight: 11, transform: nil))
        c.setFillColor(color(0xFFFFFF, 0.14))
        c.fillPath()
    }

    // 主役: Controlキーの記号「⌃」。Emacsの象徴として大きく置く
    let mark = CGMutablePath()
    mark.move(to: CGPoint(x: 268, y: 470))
    mark.addLine(to: CGPoint(x: 512, y: 748))
    mark.addLine(to: CGPoint(x: 756, y: 470))
    let stroked = mark.copy(strokingWithWidth: 96, lineCap: .round, lineJoin: .round, miterLimit: 10)

    c.saveGState()
    c.setShadow(offset: .zero, blur: 70, color: color(0x35D6FF, 0.75))
    c.addPath(stroked)
    c.setFillColor(color(0x35D6FF))
    c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(stroked)
    c.clip()
    c.drawLinearGradient(gradient([color(0x35E0FF), color(0x8B6CFF), color(0xFF4FA3)]),
                         start: CGPoint(x: 240, y: 620), end: CGPoint(x: 790, y: 520),
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.restoreGState()

    // 最後の行の末尾で打ち込み中のカーソル
    let caret = CGRect(x: 552, y: 178, width: 30, height: 70)
    c.saveGState()
    c.setShadow(offset: .zero, blur: 44, color: color(0xFF4FA3, 0.9))
    c.addPath(CGPath(roundedRect: caret, cornerWidth: 10, cornerHeight: 10, transform: nil))
    c.setFillColor(color(0xFF6DB5))
    c.fillPath()
    c.restoreGState()

    // 縁のハイライト
    c.addPath(plateShape)
    c.setStrokeColor(color(0xFFFFFF, 0.14))
    c.setLineWidth(4)
    c.strokePath()
    c.restoreGState()
}

func png(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    let c = context.cgContext
    c.interpolationQuality = .high
    c.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    draw(in: c)
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Najimacs.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try png(size: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try png(size: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try process.run()
process.waitUntilExit()
try png(size: 1024).write(to: URL(fileURLWithPath: "Resources/AppIcon-preview.png"))
print(process.terminationStatus == 0 ? "Resources/AppIcon.icns" : "iconutil failed")
