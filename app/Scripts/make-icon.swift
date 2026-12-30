import AppKit

let shape = [
    ".....oooooo.....",
    "...oo######oo...",
    "..o########sso..",
    ".o##########sso.",
    ".o###########so.",
    ".o##e####e###so.",
    ".o##ee###ee##so.",
    ".o##ee###ee##so.",
    ".o#pp#####pp#so.",
    ".o###########so.",
    "orrrrrrrrrrrrddo",
    "oddrrrrrrrrrdddo",
    ".o#######rrd#so.",
    ".o#######rrd#so.",
    ".o#######ddd#so.",
    ".o###########so.",
    ".o##########sso.",
    ".o##oo###oo#sso.",
    "..oo..ooo..ooo..",
]
let colors: [Character: UInt32] = [
    "#": 0xF4F4F6, "s": 0xBFC2D2, "e": 0x1C1C22, "r": 0xFFC53D, "d": 0xD9961A, "p": 0xF2BBA8,
]
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let side = CGFloat(size * scale)
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let inset = side * 0.098
        let box = NSRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2)
        NSColor(srgbRed: 0.110, green: 0.141, blue: 0.294, alpha: 1).setFill()
        NSBezierPath(roundedRect: box, xRadius: box.width * 0.225, yRadius: box.width * 0.225).fill()
        let exact = box.width * 0.68 / 19
        let pixel = side >= 64 ? exact.rounded(.down) : exact
        let left = ((side - pixel * 16) / 2).rounded()
        let top = ((side + pixel * 19) / 2).rounded()
        for (y, row) in shape.enumerated() {
            for (x, cell) in row.enumerated() {
                guard let hex = colors[cell] else { continue }
                NSColor(
                    srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
                    blue: CGFloat(hex & 0xff) / 255, alpha: 1
                ).setFill()
                NSRect(x: left + CGFloat(x) * pixel, y: top - CGFloat(y + 1) * pixel, width: pixel, height: pixel).fill()
            }
        }
        NSGraphicsContext.current?.flushGraphics()
        let name = scale == 1 ? "icon_\(size)x\(size).png" : "icon_\(size)x\(size)@2x.png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
    }
}
