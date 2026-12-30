// Draws the app icon: five quiet bars on a plain tile. Usage: swift scripts/make-icon.swift output.iconset
import AppKit

let folder = URL(filePath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func draw(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let s = CGFloat(pixels) / 1024
    let context = NSGraphicsContext.current!.cgContext
    context.scaleBy(x: s, y: s)

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    context.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 24 * s, color: NSColor.black.withAlphaComponent(0.25).cgColor)
    NSColor(white: 0.97, alpha: 1).setFill()
    tile.fill()
    context.setShadow(offset: .zero, blur: 0, color: nil)

    NSColor(white: 0.16, alpha: 1).setFill()
    let heights: [CGFloat] = [120, 260, 400, 260, 120]
    for (i, height) in heights.enumerated() {
        let x = 512 + CGFloat(i - 2) * 104 - 26
        NSBezierPath(roundedRect: NSRect(x: x, y: 512 - height / 2, width: 52, height: height), xRadius: 26, yRadius: 26).fill()
    }
    return bitmap.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: folder.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: folder.appending(path: "icon_\(size)x\(size)@2x.png"))
}
