import AppKit
import WebKit

enum LookChange {
    private static let block: CGFloat = 20
    private static let length = 0.8
    private static weak var curtain: Curtain?

    static func run(always: Bool = false, _ change: () -> Void) {
        curtain?.removeFromSuperview()
        let before = isDark
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }),
              window.occlusionState.contains(.visible), let content = window.contentView, let old = picture(of: content)
        else { return change() }
        change()
        guard always || isDark != before else { return }
        let holder = content.superview ?? content
        let curtain = Curtain(frame: holder === content ? content.bounds : content.frame)
        curtain.autoresizingMask = [.width, .height]
        let layer = CALayer()
        layer.contents = old
        layer.contentsGravity = .resize
        curtain.layer = layer
        curtain.wantsLayer = true
        holder.addSubview(curtain, positioned: .above, relativeTo: holder === content ? nil : content)
        self.curtain = curtain
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            fade(curtain)
        } else {
            open(curtain, from: start(in: window, curtain))
        }
    }

    private static var isDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private static func start(in window: NSWindow, _ content: NSView) -> CGPoint {
        let middle = CGPoint(x: content.bounds.midX, y: content.bounds.midY)
        if NSApp.currentEvent?.type == .keyDown { return middle }
        let spot = content.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return content.bounds.contains(spot) ? spot : middle
    }

    private static func picture(of content: NSView) -> CGImage? {
        guard let shot = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return nil }
        content.cacheDisplay(in: content.bounds, to: shot)
        guard let whole = shot.cgImage else { return nil }
        let pages = pages(in: content).map { content.convert($0.bounds, from: $0) }
        guard !pages.isEmpty, let context = CGContext(
            data: nil, width: whole.width, height: whole.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return whole }
        let size = CGRect(x: 0, y: 0, width: whole.width, height: whole.height)
        context.draw(whole, in: size)
        let scale = size.width / content.bounds.width
        for page in pages {
            let bottom = content.isFlipped ? content.bounds.height - page.maxY : page.minY
            context.clear(CGRect(x: page.minX * scale, y: bottom * scale, width: page.width * scale, height: page.height * scale))
        }
        return context.makeImage()
    }

    private static func pages(in view: NSView) -> [NSView] {
        view is WKWebView ? [view] : view.subviews.flatMap(pages)
    }

    private static func fade(_ curtain: Curtain) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            curtain.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { curtain.removeFromSuperview() }
        }
    }

    private static func open(_ curtain: Curtain, from spot: CGPoint) {
        guard let layer = curtain.layer else { return curtain.removeFromSuperview() }
        let size = curtain.bounds.size
        let mask = CAShapeLayer()
        mask.frame = curtain.bounds
        mask.fillColor = .black
        mask.path = CGPath(rect: curtain.bounds, transform: nil)
        layer.mask = mask
        let steps = CAKeyframeAnimation(keyPath: "path")
        steps.values = frames(size, from: spot)
        steps.calculationMode = .discrete
        steps.duration = length
        steps.beginTime = CACurrentMediaTime() + 0.05
        steps.isRemovedOnCompletion = false
        steps.fillMode = .forwards
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { curtain.removeFromSuperview() } }
        mask.add(steps, forKey: "open")
        CATransaction.commit()
    }

    private static func frames(_ size: CGSize, from spot: CGPoint) -> [CGPath] {
        let columns = Int((size.width / block).rounded(.up)), rows = Int((size.height / block).rounded(.up))
        let far = hypot(max(spot.x, size.width - spot.x), max(spot.y, size.height - spot.y))
        let turns = (0..<rows).map { row in
            (0..<columns).map { column in
                let away = hypot((CGFloat(column) + 0.5) * block - spot.x, (CGFloat(row) + 0.5) * block - spot.y) / far
                return away * 0.86 + .random(in: 0...0.14)
            }
        }
        let count = Int(length * 60)
        return (0...count).map { frame in
            let time = CGFloat(frame) / CGFloat(count)
            let reach = time < 0.5 ? 2 * time * time : 1 - pow(2 - 2 * time, 2) / 2
            let path = CGMutablePath()
            for (row, line) in turns.enumerated() {
                var from: Int?
                for column in 0...columns {
                    let covered = column < columns && line[column] >= reach && frame < count
                    if covered, from == nil { from = column }
                    if !covered, let start = from {
                        path.addRect(CGRect(
                            x: CGFloat(start) * block, y: CGFloat(row) * block, width: CGFloat(column - start) * block, height: block
                        ))
                        from = nil
                    }
                }
            }
            return path
        }
    }

    private final class Curtain: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
