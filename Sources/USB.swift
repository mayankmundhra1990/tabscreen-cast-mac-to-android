import Foundation
import IOKit

/// Casting over the cable: adb forwards the tablet's own localhost port to this Mac,
/// so the same page works without Wi-Fi and without a certificate warning.
final class USBLink {
    private let adb: URL, port: UInt16, token: String
    private let queue = DispatchQueue(label: "tabscreen.usb", qos: .utility)
    private var ready: Set<String> = []
    private var missing = 0, ticks = 0
    enum State { case none, approve, reconnecting, ready }
    private var state = State.none { didSet { if state != oldValue { onState?(state) } } }
    /// Developer switch: behave as if the cable were pulled out.
    private var pretendUnplugged = false
    private var timer: DispatchSourceTimer?
    var onState: ((State) -> Void)?
    var viewer: (() -> (usb: Bool, home: Bool)?)?
    var onReady: (() -> Void)?

    init?(port: UInt16, token: String) {
        guard let u = Bundle.main.url(forResource: "adb", withExtension: nil) else { return nil }
        adb = u; self.port = port; self.token = token
    }

    func start() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1, leeway: .milliseconds(300))
        t.setEventHandler { [weak self] in self?.poll() }
        t.resume(); timer = t
    }

    func togglePretendUnplugged() {
        queue.async {
            self.pretendUnplugged.toggle()
            if self.pretendUnplugged { _ = self.run(["reverse", "--remove", "tcp:\(self.port)"]) }
        }
    }

    private func poll() {
        // A page on the cable proves it works; with no cable there is nothing to ask. Neither costs a process.
        if viewer?()?.usb == true { ticks = 0; missing = 0; state = .ready; return }
        guard !pretendUnplugged, pluggedIn() else { ticks = 0; missing = 0; ready = []; state = .none; return }
        defer { ticks += 1 }
        guard ticks % (ticks < 30 ? 3 : 6) == 0 else { return }
        // Start the server on its own first: it would otherwise inherit and hold open the pipe of
        // whichever command launched it, and reading that command's output would never finish.
        _ = run(["start-server"], capture: false)
        var states: [String: String] = [:]
        for line in run(["devices"]).split(separator: "\n").dropFirst() {
            let f = line.split(separator: "\t")
            if f.count == 2 { states[String(f[0])] = String(f[1]) }
        }
        ready = ready.filter { states[$0] == "device" }
        // adb sometimes cannot see a tablet that is plugged in; restarting its server brings it back.
        // Allow it one poll to appear, and slow down if restarting keeps not helping.
        if states.isEmpty, pluggedIn() {
            missing += 1
            if missing == 2 || missing == 4 || missing % 10 == 0 {
                _ = run(["kill-server"], capture: false); _ = run(["start-server"], capture: false)
            }
            state = .reconnecting
            return
        }
        missing = 0
        for (id, state) in states where state == "device" {
            let isNew = ready.insert(id).inserted
            // Ask adb rather than remember: the forwarding vanishes whenever its server or the link restarts.
            let forwarded = run(["-s", id, "reverse", "--list"]).contains("tcp:\(port)")
            if forwarded && !isNew {
                if viewer?()?.home == true { onReady?() }
                continue
            }
            if !forwarded { _ = run(["-s", id, "reverse", "tcp:\(port)", "tcp:\(port)"]) }
            // A page that fell back to Wi-Fi is told to return, and an open one reconnects by itself.
            // Only open a new page when neither happens.
            onReady?()
            Thread.sleep(forTimeInterval: 2)
            if let v = viewer?(), v.usb || v.home { continue }
            _ = run(["-s", id, "shell", "am", "start", "-a", "android.intent.action.VIEW", "-p", "com.android.chrome",
                     "--es", "com.android.browser.application_id", "local.tabscreen",   // reuse one tab
                     "-d", "http://localhost:\(port)/?k=\(token)"])
        }
        state = !ready.isEmpty ? .ready : states.values.contains("unauthorized") ? .approve : .none
    }

    /// Whether any attached USB device offers Android debugging, regardless of what adb thinks.
    private func pluggedIn() -> Bool {
        let match = IOServiceMatching("IOUSBHostInterface") as NSMutableDictionary
        match["IOPropertyMatch"] = ["bInterfaceClass": 255, "bInterfaceSubClass": 66, "bInterfaceProtocol": 1]
        let service = IOServiceGetMatchingService(kIOMainPortDefault, match)
        defer { if service != 0 { IOObjectRelease(service) } }
        return service != 0
    }

    private func run(_ args: [String], capture: Bool = true) -> String {
        let p = Process(), out = Pipe()
        p.executableURL = adb; p.arguments = args
        // adb's native Mac USB driver recovers from link errors that leave its default one stuck.
        p.environment = ProcessInfo.processInfo.environment.merging(["ADB_LIBUSB": "0"]) { $1 }
        p.standardOutput = capture ? out : FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let limit = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: limit)
        p.waitUntilExit(); limit.cancel()
        guard capture else { return "" }
        // Take what has been written without waiting for end of file: if adb had to start its server,
        // that server keeps the pipe open for good. The output is far smaller than the pipe's buffer.
        let fd = out.fileHandleForReading.fileDescriptor
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        var buf = [UInt8](repeating: 0, count: 65536)
        let n = read(fd, &buf, buf.count)
        return String(decoding: buf.prefix(max(n, 0)), as: UTF8.self)
    }
}
