import AppKit
import CoreImage.CIFilterBuiltins

/// Everything the window and menu show.
struct UIState {
    var link = Streamer.Link.none
    var switching = false
    var usb = USBLink.State.none
    var screenAllowed = true
    var touchOn = true, touchAllowed = true
    var address: String?
    var url = ""
    var backup: Bool?
    var figures = ""
    var fatal: String?

    var connected: Bool { link == .usb || link == .wifi }
    var needsAttention: Bool { fatal != nil || !screenAllowed || (usb == .approve && !connected) }
    var menuLine: String {
        if needsAttention { return "Needs attention" }
        switch link {
        case .usb: return "Connected by cable"
        case .wifi: return "Connected over Wi-Fi"
        default: return switching ? "Switching connection…" : "Waiting for tablet"
        }
    }
}

enum Action: Int { case copyLink, arrange, screenSettings, relaunch, touchSettings, touchOff, showCode, quit }

/// The window. Built when shown and thrown away when closed, so it costs nothing in between.
final class Panel: NSObject, NSWindowDelegate {
    let window: NSWindow
    var onAction: ((Action) -> Void)?
    var onClose: (() -> Void)?
    var showCode = false
    private let stack = NSStackView()
    private let figures = NSTextField(labelWithString: "")
    private let width: CGFloat = 312

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 300), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        window.title = "TabScreen"; window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false; window.delegate = self
        stack.orientation = .vertical; stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 40, left: 24, bottom: 20, right: 24)
        window.contentView = stack
        figures.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular); figures.textColor = .secondaryLabelColor
    }

    func windowWillClose(_ n: Notification) { onClose?() }
    func setFigures(_ s: String) { if figures.stringValue != s { figures.stringValue = s } }

    func render(_ s: UIState) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if let f = s.fatal {
            header("xmark.octagon.fill", .systemRed, "TabScreen could not start", f)
            buttons([("Quit", .quit), ("Try Again", .relaunch)])
        } else if !s.screenAllowed {
            header("exclamationmark.triangle.fill", .systemOrange, "Allow TabScreen to show your screen",
                   "In System Settings, turn on TabScreen under Screen & System Audio Recording. Then reopen TabScreen.")
            buttons([("Reopen", .relaunch), ("Open Settings…", .screenSettings)])
        } else if s.connected {
            if s.link == .usb { header("cable.connector", .systemGreen, "Connected by cable", "Your tablet is an extra screen. Tap it once for full screen.") }
            else { header("wifi", .systemGreen, "Connected over Wi-Fi", "For a smoother picture, plug in the USB cable.") }
            touchNotice(s)
            if s.link == .usb {
                if s.address == nil { row("wifi.slash", "Wi-Fi backup: this Mac is not on Wi-Fi") }
                else if s.backup == true { row("checkmark.circle.fill", "Wi-Fi takes over if you unplug", .systemGreen) }
                else if s.backup == false { row("wifi.exclamationmark", "To keep the picture when you unplug, tap the message on your tablet", .systemOrange) }
            }
            if showCode { code(s) }
            buttons([(showCode ? "Hide Code" : "Show Code", .showCode), ("Arrange Displays…", .arrange)])
            figures.stringValue = s.figures; stack.addArrangedSubview(figures)
        } else if s.usb == .approve {
            header("lock.shield", .systemOrange, "Allow this Mac on your tablet",
                   "Unlock the tablet and tap Allow on “Allow USB debugging?”. Tick “Always allow from this computer”.")
            if showCode { code(s) }
            buttons([(showCode ? "Hide Code" : "Use Wi-Fi Instead", .showCode)])
        } else if s.switching {
            header("arrow.triangle.2.circlepath", .systemBlue, "Reconnecting…", "Your windows stay where they are.")
        } else if s.address == nil {
            header("wifi.slash", .secondaryLabelColor, "No Wi-Fi network", "Plug in the USB cable, or connect this Mac to the same Wi-Fi as the tablet.")
        } else {
            header("rectangle.on.rectangle", .controlAccentColor, "Connect your tablet", s.usb == .none ? "Plug in the USB cable, or scan this code with the tablet's camera."
                   : "Opening on the tablet by cable. You can also scan this code to use Wi-Fi.")
            code(s)
        }
        stack.layoutSubtreeIfNeeded()
        let size = NSSize(width: 360, height: stack.fittingSize.height), old = window.frame
        window.setContentSize(size)
        if window.isVisible { window.setFrameTopLeftPoint(NSPoint(x: old.minX, y: old.maxY)) }
    }

    // MARK: Pieces

    private func text(_ s: String, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .regular, width w: CGFloat? = nil) -> NSTextField {
        let t = NSTextField(wrappingLabelWithString: s)
        t.font = .systemFont(ofSize: size, weight: weight); t.textColor = color; t.isSelectable = false
        t.preferredMaxLayoutWidth = w ?? width
        return t
    }

    private func symbol(_ name: String, _ size: CGFloat, _ color: NSColor) -> NSImageView {
        guard let i = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { preconditionFailure("missing symbol \(name)") }
        let v = NSImageView(image: i.withSymbolConfiguration(.init(pointSize: size, weight: .medium))!)
        v.contentTintColor = color
        return v
    }

    private func header(_ icon: String, _ color: NSColor, _ title: String, _ sub: String) {
        let t = text(title, 17, .labelColor, .semibold), d = text(sub, 13, .secondaryLabelColor)
        for x in [t, d] { x.alignment = .center }
        let v = NSStackView(views: [symbol(icon, 30, color), t, d])
        v.orientation = .vertical; v.spacing = 6; v.setCustomSpacing(12, after: v.arrangedSubviews[0])
        stack.addArrangedSubview(v)
    }

    private func row(_ icon: String, _ s: String, _ color: NSColor = .secondaryLabelColor) {
        let v = NSStackView(views: [symbol(icon, 13, color), text(s, 12, .secondaryLabelColor, width: width - 30)])
        v.spacing = 8
        stack.addArrangedSubview(v)
    }

    private func touchNotice(_ s: UIState) {
        guard s.touchOn, !s.touchAllowed else { return }
        row("hand.tap", "To control the Mac by touch, allow TabScreen under Accessibility.", .systemOrange)
        buttons([("Not Now", .touchOff), ("Open Settings…", .touchSettings)])
    }

    private func buttons(_ list: [(String, Action)]) {
        let v = NSStackView(views: list.map { title, a in
            let b = NSButton(title: title, target: self, action: #selector(press)); b.tag = a.rawValue; b.controlSize = .large
            return b
        })
        v.spacing = 10
        stack.addArrangedSubview(v)
    }

    @objc private func press(_ b: NSButton) {
        guard let a = Action(rawValue: b.tag) else { return }
        if a == .copyLink {
            b.title = "Copied"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { b.title = "Copy Link" }
        }
        onAction?(a)
    }

    private func code(_ s: UIState) {
        guard let address = s.address else { return }
        let tile = NSView(); tile.wantsLayer = true
        tile.layer?.backgroundColor = .white; tile.layer?.cornerRadius = 14
        let q = NSImageView(image: Panel.qr(s.url)); q.imageScaling = .scaleNone
        q.setAccessibilityLabel("Code to connect over Wi-Fi")
        tile.addSubview(q); q.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([tile.widthAnchor.constraint(equalToConstant: 212), tile.heightAnchor.constraint(equalToConstant: 212),
            q.centerXAnchor.constraint(equalTo: tile.centerXAnchor), q.centerYAnchor.constraint(equalTo: tile.centerYAnchor)])
        stack.addArrangedSubview(tile)
        // The full link holds the private key, so it can be copied but is never written out.
        let ip = text(address, 12, .secondaryLabelColor); ip.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let copy = NSButton(title: "Copy Link", target: self, action: #selector(press)); copy.tag = Action.copyLink.rawValue
        let line = NSStackView(views: [ip, copy]); line.spacing = 10
        stack.addArrangedSubview(line)
        let tip = text("First time on Wi-Fi, Chrome shows a warning. Tap Advanced, then Proceed.", 11, .secondaryLabelColor)
        tip.alignment = .center
        stack.addArrangedSubview(tip)
    }

    /// Drawn at a whole number of pixels per module so it stays crisp.
    private static func qr(_ s: String) -> NSImage {
        let f = CIFilter.qrCodeGenerator(); f.message = Data(s.utf8); f.correctionLevel = "M"
        guard let o = f.outputImage else { return NSImage() }
        let k = floor(376 / o.extent.width)
        let big = o.samplingNearest().transformed(by: CGAffineTransform(scaleX: k, y: k))
        guard let cg = CIContext().createCGImage(big, from: big.extent) else { return NSImage() }
        return NSImage(cgImage: cg, size: NSSize(width: big.extent.width / 2, height: big.extent.height / 2))
    }

    /// Developer check: draws every state to PNG files without touching the running app.
    static func renderAll(to dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var b = UIState(); b.address = "192.168.1.20"; b.url = "https://192.168.1.20:8787/?k=0123456789abcdef0123456789abcdef"
        b.figures = "Fast  ·  58 fps  ·  62 ms  ·  7.4 Mbit/s"
        func with(_ f: (inout UIState) -> Void) -> UIState { var s = b; f(&s); return s }
        let all: [(String, UIState)] = [
            ("waiting", b), ("usb", with { $0.link = .usb; $0.backup = true }), ("usb-no-backup", with { $0.link = .usb; $0.backup = false }),
            ("wifi", with { $0.link = .wifi }), ("touch", with { $0.link = .usb; $0.touchAllowed = false; $0.backup = true }),
            ("approve", with { $0.usb = .approve }), ("switching", with { $0.switching = true }), ("no-network", with { $0.address = nil }),
            ("permission", with { $0.screenAllowed = false }), ("error", with { $0.fatal = "Another copy of TabScreen may be running. Quit it and try again." })]
        for (name, s) in all { for dark in [false, true] {
            let p = Panel()
            p.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            p.stack.wantsLayer = true
            p.render(s)
            let v = p.stack; v.layoutSubtreeIfNeeded()
            p.window.appearance!.performAsCurrentDrawingAppearance { v.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor }
            let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(dark ? "dark" : "light").png"))
        } }
    }
}
