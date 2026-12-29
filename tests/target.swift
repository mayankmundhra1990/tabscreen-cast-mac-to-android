// Covers the "Samsung Tab" display and prints every mouse event it receives, in tablet pixels.
import AppKit
let secs = Double(CommandLine.arguments.dropFirst().first ?? "12")!
setvbuf(stdout, nil, _IOLBF, 0)
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
guard let scr = NSScreen.screens.first(where: { $0.localizedName.contains("Samsung Tab") }) else { print("no tablet display"); exit(1) }
var drags = 0, sx = 0.0, sy = 0.0, scrolls = 0
final class V: NSView {
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func draw(_ r: NSRect) { NSColor.darkGray.setFill(); bounds.fill() }
    func say(_ n: String, _ e: NSEvent) {
        if scrolls > 0 { print("scroll x\(scrolls): dx=\(Int(sx)) dy=\(Int(sy))"); scrolls = 0; sx = 0; sy = 0 }
        let p = convert(e.locationInWindow, from: nil), k = 2560 / bounds.width
        print("\(n) at \(Int(p.x * k)),\(Int(p.y * k)) clicks=\(e.clickCount)" + (drags > 0 && n.hasSuffix("up") ? " after \(drags) drag moves" : "")); if n.hasSuffix("up") { drags = 0 }
    }
    override func mouseDown(with e: NSEvent) { say("left down", e) }
    override func mouseUp(with e: NSEvent) { say("left up", e) }
    override func rightMouseDown(with e: NSEvent) { say("right down", e) }
    override func rightMouseUp(with e: NSEvent) { say("right up", e) }
    override func mouseDragged(with e: NSEvent) { drags += 1 }
    override func scrollWheel(with e: NSEvent) { scrolls += 1; sx += e.scrollingDeltaX; sy += e.scrollingDeltaY }
}
let w = NSWindow(contentRect: scr.frame, styleMask: .borderless, backing: .buffered, defer: false)
w.level = .screenSaver; w.contentView = V(frame: NSRect(origin: .zero, size: scr.frame.size)); w.setFrame(scr.frame, display: true); w.orderFrontRegardless()
print("ready")
DispatchQueue.main.asyncAfter(deadline: .now() + secs) { if scrolls > 0 { print("scroll x\(scrolls): dx=\(Int(sx)) dy=\(Int(sy))") }; exit(0) }
app.run()
