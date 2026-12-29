import AppKit

// 取零一标记的开口、斜切和底边，右上角的笔画指向下方托盘。
func drawMark(_ size: CGFloat, occupied: CGFloat) {
    let transform = NSAffineTransform()
    let scale = size * occupied / 176
    transform.translateX(by: size * (1 - occupied) / 2, yBy: size * (1 + occupied) / 2)
    transform.scaleX(by: scale, yBy: -scale)
    transform.concat()
    let frame = NSBezierPath()
    func move(_ x: CGFloat, _ y: CGFloat) { frame.move(to: .init(x: x, y: y)) }
    func line(_ x: CGFloat, _ y: CGFloat) { frame.line(to: .init(x: x, y: y)) }
    func curve(_ x: CGFloat, _ y: CGFloat, _ ax: CGFloat, _ ay: CGFloat, _ bx: CGFloat, _ by: CGFloat) {
        frame.curve(to: .init(x: x, y: y), controlPoint1: .init(x: ax, y: ay), controlPoint2: .init(x: bx, y: by))
    }
    move(24,0); line(108,0); curve(111,6,113,0,115,2)
    line(91,26); curve(83,29,88,29,87,29); line(42,29)
    curve(30,41,35,29,30,34); line(30,134)
    curve(42,146,30,141,35,146); line(134,146)
    curve(146,134,141,146,146,141); line(146,100)
    curve(150,91,146,96,147,94); line(170,71)
    curve(176,74,174,67,176,69); line(176,152)
    curve(152,176,176,165.25,165.25,176); line(24,176)
    curve(0,152,10.75,176,0,165.25); line(0,24)
    curve(24,0,0,10.75,10.75,0)
    frame.close()
    // 上端与外框的切角平行，箭尖与底横之间留白，16 像素下也能辨认。
    move(174,1); curve(176,4,176,-1,178,1)
    line(104,76); line(104,86); line(132,73)
    curve(135,77,136,71,138,74); line(93,121)
    curve(84,121,90,124,87,124); line(44,79)
    curve(47,74,41,76,43,72); line(73,86)
    line(73,65); curve(79,52,73,60,75,56)
    line(126,5); curve(138,0,129,2,132,0); line(174,0)
    frame.close()
    NSColor.white.setFill()
    frame.fill()
}

func render(_ side: Int, tile: Bool) throws -> Data {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { fatalError() }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(side)
    if tile {
        let tile = NSBezierPath(roundedRect: .init(x: s*0.08, y: s*0.08, width: s*0.84, height: s*0.84),
                                xRadius: s*0.198, yRadius: s*0.198)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.26)
        shadow.shadowBlurRadius = s * 0.022
        shadow.shadowOffset = .init(width: 0, height: -s*0.009)
        shadow.set()
        NSColor.black.setFill()
        tile.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: NSColor(white: 0.156, alpha: 1), ending: NSColor(white: 0.025, alpha: 1))?
            .draw(in: tile, angle: -72)
        tile.lineWidth = max(0.65, s*0.004)
        NSColor(white: 1, alpha: 0.23).setStroke()
        tile.stroke()
    }
    drawMark(s, occupied: tile ? (side <= 32 ? 0.56 : 0.512) : 0.94)
    return rep.representation(using: .png, properties: [:])!
}

let folder = URL(filePath: CommandLine.arguments[1])
let assets = URL(filePath: CommandLine.arguments[2])
for n in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
        try render(n * scale, tile: true).write(to: folder.appending(path: name))
    }
}
try render(256, tile: false).write(to: assets.appending(path: "Mark.png"))
try render(512, tile: true).write(to: assets.appending(path: "Icon.png"))
let sizes = [16,24,32,48,64,128,256]
var ico = Data()
func put<T: FixedWidthInteger>(_ n: T) {
    var value = n.littleEndian
    withUnsafeBytes(of: &value) { ico.append(contentsOf: $0) }
}
put(UInt16(0)); put(UInt16(1)); put(UInt16(sizes.count))
var payload = Data()
for n in sizes {
    let image = try render(n, tile: true)
    put(UInt8(n % 256)); put(UInt8(n % 256)); put(UInt16(0)); put(UInt16(1)); put(UInt16(32))
    put(UInt32(image.count)); put(UInt32(6 + sizes.count*16 + payload.count))
    payload.append(image)
}
ico.append(payload)
try ico.write(to: assets.appending(path: "Icon.ico"))
