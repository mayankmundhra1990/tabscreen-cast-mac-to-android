// Fills the "Samsung Tab" display with scrolling text and a moving bar for N seconds.
import AppKit
let secs = Double(CommandLine.arguments.dropFirst().first ?? "12")!
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
guard let scr = NSScreen.screens.first(where: { $0.localizedName.contains("Samsung Tab") }) else { print("no tablet display"); exit(1) }
final class V: NSView {
    let t0 = CACurrentMediaTime()
    let text = (0..<60).map { "Line \($0)  The quick brown fox jumps over the lazy dog 0123456789 {}[]()<>  \($0 * 7919)" }.joined(separator: "\n") as NSString
    override var isFlipped: Bool { true }
    override func draw(_ r: NSRect) {
        let t = CACurrentMediaTime() - t0
        NSColor.white.setFill(); bounds.fill()
        text.draw(at: NSPoint(x: 20, y: -CGFloat((t * 200).truncatingRemainder(dividingBy: 300))), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 15, weight: .regular)])
        NSColor.systemRed.setFill(); NSRect(x: (t * 600).truncatingRemainder(dividingBy: bounds.width), y: 0, width: 60, height: bounds.height).fill()
    }
    var n = 0
    let still = CommandLine.arguments.contains("still")     // one unchanging page
    let typing = CommandLine.arguments.contains("typing")   // 5 changes a second instead of 60
    @objc func tick() { n += 1; if still { return }; if !typing || n % 12 == 0 { needsDisplay = true } }
}
let w = NSWindow(contentRect: scr.frame, styleMask: .borderless, backing: .buffered, defer: false)
w.level = .screenSaver; let v = V(frame: w.contentLayoutRect); w.contentView = v; w.setFrame(scr.frame, display: true); w.orderFrontRegardless()
let l = v.displayLink(target: v, selector: #selector(V.tick)); l.add(to: .main, forMode: .common)
DispatchQueue.main.asyncAfter(deadline: .now() + secs) { exit(0) }
app.run()
