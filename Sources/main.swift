import AppKit
import Network

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let queue = DispatchQueue(label: "tabscreen", qos: .userInteractive)
    private let port: UInt16 = 8787
    private var server: Server!
    private var streamer: Streamer!
    private var usb: USBLink?
    private let network = NWPathMonitor()
    private var item: NSStatusItem!
    private var panel: Panel?
    private var figures: Timer?
    private var opened = false                  // opened by itself rather than by the user
    private var token = "", state = UIState()
    private var signalSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.menu = NSMenu(); item.menu!.delegate = self
        state.touchOn = UserDefaults.standard.object(forKey: "touch") as? Bool ?? true
        checkPermissions()
        do {
            let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("TabScreen")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            token = try loadToken(dir)
            let page = try Data(contentsOf: Bundle.main.url(forResource: "index", withExtension: "html")!)
            streamer = Streamer(queue: queue)
            streamer.touchEnabled = state.touchOn
            streamer.onLink = { l in DispatchQueue.main.async { self.linkChanged(l) } }
            streamer.onNeedsTouchPermission = { DispatchQueue.main.async { CGRequestPostEventAccess(); self.checkPermissions(); self.update() } }
            server = Server(queue: queue, token: token, page: page)
            server.onClient = { [streamer] c, w, h in streamer!.attach(c, width: w, height: h) }
            server.onState = { s in DispatchQueue.main.async { if s != nil { self.fail("Another copy of TabScreen may be running. Quit it and try again.") } } }
            try server.start(port: port, identity: try Identity.load(from: dir))
            try server.startLoopback(port: port + 1)
            usb = USBLink(port: port + 1, token: token)
            usb?.viewer = { [streamer] in streamer!.viewer }
            usb?.onReady = { [streamer] in streamer!.offerUSB() }
            usb?.onState = { s in DispatchQueue.main.async { self.state.usb = s; self.update(); if s == .approve { self.autoOpen() } } }
            usb?.start()
        } catch { fail(error.localizedDescription) }
        network.pathUpdateHandler = { _ in self.networkChanged() }
        network.start(queue: .main)
        update()
        // Stay out of the way if the tablet connects by itself.
        if !state.screenAllowed { autoOpen() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.autoOpen() } }

        // Developer switch: `kill -USR1` pretends to pull out, or put back, the cable.
        signal(SIGUSR1, SIG_IGN)
        signalSource = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        signalSource?.setEventHandler { self.usb?.togglePretendUnplugged(); self.streamer?.cutUSB() }
        signalSource?.resume()
    }

    func applicationWillTerminate(_ n: Notification) { streamer?.shutdown() }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { showWindow(); return false }

    private func loadToken(_ dir: URL) throws -> String {
        let f = dir.appendingPathComponent("token")
        if let t = try? String(contentsOf: f, encoding: .utf8), t.count == 32 { return t }
        var b = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, 16, &b) == errSecSuccess else { throw NSError(domain: "random", code: 1) }
        let t = b.map { String(format: "%02x", $0) }.joined()
        try t.write(to: f, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.path)
        return t
    }

    // MARK: State

    private func fail(_ s: String) { state.fatal = s; update(); autoOpen() }

    private func linkChanged(_ l: Streamer.Link) {
        let was = state.connected
        state.link = l
        if case .failed(let m) = l { checkPermissions(); if state.screenAllowed { state.fatal = m }; autoOpen() }
        if state.connected { state.switching = false; state.fatal = nil }
        else if was, l == .none {
            state.switching = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { if !self.state.connected { self.state.switching = false; self.update() } }
        }
        update()
        if state.connected, opened {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.opened, self.state.connected { self.panel?.window.close() } }
        }
    }

    private func networkChanged() {
        let all = localAddresses()
        state.address = all.first
        state.url = all.first.map { "https://\($0):\(port)/?k=\(token)" } ?? ""
        queue.async { self.streamer?.addresses = all }
        update()
    }

    private func checkPermissions() {
        state.screenAllowed = CGPreflightScreenCaptureAccess()
        state.touchAllowed = Input.allowed
    }

    private func update() {
        let name = state.needsAttention ? "exclamationmark.triangle" : "rectangle.on.rectangle"
        item.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "TabScreen: " + state.menuLine)
        panel?.render(state)
    }

    // MARK: Window

    private func autoOpen() {
        guard panel == nil, !state.connected || state.needsAttention else { return }
        opened = true; open(); panel?.window.orderFrontRegardless()
    }

    @objc private func showWindow() {
        opened = false
        if panel == nil { open() }
        NSApp.activate(ignoringOtherApps: true); panel?.window.makeKeyAndOrderFront(nil)
    }

    private func open() {
        checkPermissions()
        let p = Panel(); panel = p
        p.onAction = { [weak self] in self?.act($0) }
        p.onClose = { [weak self] in self?.figures?.invalidate(); self?.figures = nil; DispatchQueue.main.async { self?.panel = nil } }
        p.render(state)
        p.window.center(); p.window.setFrameAutosaveName("TabScreen")
        // Speed figures and permissions are only looked at while someone can see them.
        figures = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, let p = self.panel, p.window.occlusionState.contains(.visible) else { return }
            let before = (self.state.screenAllowed, self.state.touchAllowed, self.state.backup)
            self.checkPermissions()
            if let s = self.streamer?.summary { self.state.figures = s.figures; self.state.backup = s.backup }
            if before != (self.state.screenAllowed, self.state.touchAllowed, self.state.backup) { self.update() }
            p.setFigures(self.state.figures)
        }
    }

    private func settings(_ s: String) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:" + s)!) }

    private func act(_ a: Action) {
        switch a {
        case .copyLink: copyLink()
        case .arrange: arrange()
        case .screenSettings: CGRequestScreenCaptureAccess(); settings("com.apple.preference.security?Privacy_ScreenCapture")
        case .touchSettings: touchSettings()
        case .touchOff: toggleTouch()
        case .showCode: panel?.showCode.toggle(); update()
        case .quit: NSApp.terminate(nil)
        case .relaunch:
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
            try? p.run(); NSApp.terminate(nil)
        }
    }

    @objc private func arrange() { settings("com.apple.Displays-Settings.extension") }
    @objc private func touchSettings() { CGRequestPostEventAccess(); settings("com.apple.preference.security?Privacy_Accessibility") }
    @objc private func copyLink() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(state.url, forType: .string) }
    @objc private func toggleTouch() {
        state.touchOn.toggle()
        UserDefaults.standard.set(state.touchOn, forKey: "touch")
        let on = state.touchOn
        queue.async { self.streamer?.touchEnabled = on }
        update()
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        checkPermissions()
        m.removeAllItems()
        m.autoenablesItems = false
        func add(_ title: String, _ action: Selector?, enabled: Bool = true) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: ""); i.target = self; i.isEnabled = enabled; m.addItem(i); return i
        }
        _ = add(state.menuLine, nil, enabled: false)
        m.addItem(.separator())
        add("Touch Control", #selector(toggleTouch)).state = state.touchOn ? .on : .off
        if state.touchOn, !state.touchAllowed { add("Needs Permission…", #selector(touchSettings)).indentationLevel = 1 }
        _ = add("Arrange Displays…", #selector(arrange))
        _ = add("Copy Wi-Fi Link", #selector(copyLink), enabled: state.address != nil)
        _ = add("Show Window", #selector(showWindow))
        m.addItem(.separator())
        m.addItem(withTitle: "Quit TabScreen", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    /// IPv4 addresses on hardware interfaces, lowest interface first (en0 is Wi-Fi on laptops).
    private func localAddresses() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var out: [(Int, String)] = []
        for p in sequence(first: list!, next: { $0.pointee.ifa_next }) {
            guard let a = p.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: p.pointee.ifa_name)
            var h = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(a, socklen_t(a.pointee.sa_len), &h, socklen_t(h.count), nil, 0, NI_NUMERICHOST)
            let ip = String(cString: h)
            if name.hasPrefix("en"), let n = Int(name.dropFirst(2)), !ip.hasPrefix("169.254") { out.append((n, ip)) }
        }
        return out.sorted { $0.0 < $1.0 }.map { $0.1 }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if let i = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > i + 1 {
    Panel.renderAll(to: CommandLine.arguments[i + 1])
    exit(0)
}
let delegate = App()
app.delegate = delegate
app.run()
