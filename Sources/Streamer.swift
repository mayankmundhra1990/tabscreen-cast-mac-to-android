import CoreMedia
import Foundation
import QuartzCore
import ScreenCaptureKit

/// Tablet connects -> extra display appears -> capture -> encode -> send.
/// Everything here runs on `queue` except creating and removing the display, which is on main.
final class Streamer: NSObject, SCStreamOutput, SCStreamDelegate {
    let queue: DispatchQueue
    enum Link: Equatable { case none, usb, wifi, failed(String) }
    /// Called on `queue` when the connection changes; never for routine figures.
    var onLink: ((Link) -> Void)?
    var onNeedsTouchPermission: (() -> Void)?
    private let input = Input()
    private var askedTouch = false
    private var figures = ""
    /// Whether the open page has confirmed it can fall back to Wi-Fi.
    private var backup: Bool?
    private var stopLater: DispatchWorkItem?
    private var refine: DispatchSourceTimer?
    private var size = (0, 0)
    private var activity: NSObjectProtocol?

    private var client: Client?
    private var generation = 0
    private var display: ExtraDisplay?          // main thread only
    private var removal: DispatchWorkItem?      // main thread only
    private var stream: SCStream?
    private var encoder: Encoder?

    private var latest: CVPixelBuffer?
    private var waiting = false                 // `latest` has not been sent yet
    private var repeating = false               // `latest` is a resend; leave it out of the speed figures
    private var needKey = true
    private var seq: UInt32 = 0
    private var inFlight: [UInt32: Double] = [:]
    private var lastAck = 0.0, lastHeard = 0.0, lastSend = 0.0
    private var refinements = 0
    // Each link keeps its own pace, so moving to Wi-Fi does not start with a USB-sized burst.
    private var usb = true
    private var rates = [true: 30_000_000, false: 12_000_000]
    private var bitrate: Int { get { rates[usb]! } set { rates[usb] = newValue } }
    private var bitrateRange: ClosedRange<Int> { 6_000_000...(usb ? 50_000_000 : 25_000_000) }
    private var lastRateChange = 0.0
    private var delays: [Double] = [], shown: [Double] = [], bytes = 0
    private var undrawn: [UInt32: Double] = [:]
    private let logFile = ProcessInfo.processInfo.environment["TABSCREEN_LOG"].flatMap { fopen($0, "a") }
    private var timer: DispatchSourceTimer?

    /// Sending more than this ahead of the tablet only builds up delay.
    private let maxInFlight = 3

    init(queue: DispatchQueue) { self.queue = queue }

    var viewer: (usb: Bool, home: Bool)? { queue.sync { client.map { ($0.isUSB, $0.home) } } }
    var summary: (figures: String, backup: Bool?) { queue.sync { (figures, backup) } }

    /// The Mac's Wi-Fi addresses, which the USB page uses if the cable is pulled.
    var addresses: [String] = [] { didSet { if addresses != oldValue { client?.send(text: "a" + addresses.joined(separator: ",")) } } }
    var touchEnabled = true { didSet { if !touchEnabled { input.release() } } }

    /// The cable is ready again: ask a page that fell back to Wi-Fi to return.
    func offerUSB() { queue.async { if let c = self.client, c.home, !c.isUSB { c.send(text: "u") } } }
    func cutUSB() { queue.async { if let c = self.client, c.isUSB { c.cut() } } }
    func shutdown() { queue.sync { input.release(); client?.close() } }

    func attach(_ c: Client, width: Int, height: Int) {
        generation += 1         // first, so the old viewer's closing does not stop the capture
        let gen = generation
        input.release()
        client?.close(client?.page == c.page && !c.page.isEmpty ? 4003 : 4000)
        // Landscape, even, and within what H.264 decoders handle at 60 fps.
        var w = Double(max(width, height)), h = Double(min(width, height))
        if w < 640 || h < 400 || w > h * 3 { w = 2560; h = 1600 }
        let k = min(1, 2800 / w, 1800 / h)
        let pw = Int(w * k) / 4 * 4, ph = Int(h * k) / 4 * 4

        client = c
        reset()
        c.onText = { [weak self] in self?.heard($0) }
        c.onClose = { [weak self] in self?.closed(gen) }
        c.begin()
        usb = c.isUSB
        backup = nil
        c.send(text: "a" + addresses.joined(separator: ","))
        if activity == nil { activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Streaming the display") }
        stopLater?.cancel(); stopLater = nil
        onLink?(usb ? .usb : .wifi)
        if stream != nil, size == (pw, ph) {
            // Same display, new link: carry on with a fresh key frame instead of restarting capture.
            encoder?.setBitrate(bitrate)
            waiting = latest != nil; refinements = 4
            pump()
            DispatchQueue.main.async { self.removal?.cancel(); self.removal = nil }
        } else {
            stopCapture()
            size = (pw, ph)
            DispatchQueue.main.async { self.prepareDisplay(pw, ph, gen) }
        }
    }

    private func reset() {
        needKey = true; repeating = false; inFlight = [:]; undrawn = [:]; refinements = 0
        lastAck = CACurrentMediaTime(); lastHeard = lastAck; lastSend = 0
        delays = []; shown = []; bytes = 0
    }

    private func prepareDisplay(_ w: Int, _ h: Int, _ gen: Int) {
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            return fail("Allow Screen Recording for TabScreen on the Mac, then reopen TabScreen.", gen)
        }
        removal?.cancel(); removal = nil
        if display?.pixelWidth != w || display?.pixelHeight != h {
            display = nil
            display = ExtraDisplay(pixelWidth: w, pixelHeight: h)
        }
        guard let d = display else { return fail("macOS refused to create the extra display.", gen) }
        let id = d.id
        Task {
            do {
                var found: SCDisplay?
                for _ in 0..<50 where found == nil {
                    found = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                        .displays.first { $0.displayID == id }
                    if found == nil { try await Task.sleep(nanoseconds: 100_000_000) }
                }
                guard let found else { return self.fail("The extra display did not appear.", gen) }
                await MainActor.run { d.ensureExtendedAndSharp() }

                let cfg = SCStreamConfiguration()
                cfg.width = w; cfg.height = h
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
                cfg.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                cfg.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
                cfg.colorSpaceName = CGColorSpace.sRGB
                cfg.queueDepth = 6
                cfg.showsCursor = true
                let s = SCStream(filter: SCContentFilter(display: found, excludingWindows: []), configuration: cfg, delegate: self)
                try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
                self.queue.async { self.input.display = id; self.run(s, w, h, gen) }
            } catch {
                self.fail(error.localizedDescription, gen)
            }
        }
    }

    private func run(_ s: SCStream, _ w: Int, _ h: Int, _ gen: Int) {
        guard gen == generation, client != nil else { return }
        stopCapture()
        guard let e = Encoder(width: w, height: h, bitrate: bitrate) else { return fail("The video encoder could not start.", gen) }
        encoder = e; stream = s
        s.startCapture { [weak self] err in
            if let err { self?.fail(err.localizedDescription, gen) }
        }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(100))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume(); timer = t
    }

    private func stopCapture() {
        timer?.cancel(); timer = nil
        refine?.cancel(); refine = nil
        waiting = false
        stream?.stopCapture { _ in }
        stream = nil; encoder = nil; latest = nil
    }

    private func fail(_ msg: String, _ gen: Int) {
        queue.async {
            guard gen == self.generation, let c = self.client else { return }
            c.send(text: "m" + msg)
            c.close(4001)
            self.stopCapture()
            self.onLink?(.failed(msg))
        }
    }

    private func closed(_ gen: Int) {
        guard gen == generation else { return }
        input.release()
        client = nil
        onLink?(.none)
        // Keep capturing for a moment: a page changing links is back almost at once.
        let stop = DispatchWorkItem { [weak self] in
            guard let self, self.client == nil else { return }
            self.stopCapture()
            if let a = self.activity { ProcessInfo.processInfo.endActivity(a); self.activity = nil }
        }
        stopLater?.cancel(); stopLater = stop
        queue.asyncAfter(deadline: .now() + 3, execute: stop)
        DispatchQueue.main.async {
            // Short grace period so a Wi-Fi blip does not shuffle windows around.
            let w = DispatchWorkItem { [weak self] in self?.display = nil }
            self.removal?.cancel(); self.removal = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: w)
        }
    }

    // MARK: Frames

    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard s === stream, let image = b.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue else { return }
        if !waiting, latest != nil {
            let rects = (info[.dirtyRects] as? [NSDictionary] ?? []).compactMap { CGRect(dictionaryRepresentation: $0) }
            if isCaptureDot(rects) { return }
        }
        latest = image; waiting = true; repeating = false; refinements = 4
        pump()
    }

    /// macOS shows a dot in the top-right corner while the screen is captured, and it pulses about ten times
    /// a second. Sending that would keep everything busy on a still screen; the next real change includes it.
    private func isCaptureDot(_ dirty: [CGRect]) -> Bool {
        guard dirty.count == 1, let r = dirty.first else { return false }
        return r.minY < 2 && r.width <= 48 && r.height <= 48 && r.maxX >= CGFloat(size.0) - 2
    }

    func stream(_ s: SCStream, didStopWithError error: Error) {
        queue.async { if s === self.stream { self.fail("Capture stopped: \(error.localizedDescription)", self.generation) } }
    }

    /// Sends the newest image if the tablet is keeping up. Older unsent images are simply replaced,
    /// so a slow moment costs smoothness, never delay.
    private func pump() {
        guard waiting, inFlight.count < maxInFlight, let image = latest, let e = encoder, client != nil else { return }
        waiting = false
        seq &+= 1
        let n = seq, gen = generation, now = CACurrentMediaTime(), key = needKey
        needKey = false; inFlight[n] = now; if !repeating { undrawn[n] = now }; lastSend = now
        scheduleRefinement()
        e.encode(image, time: CMTime(seconds: now, preferredTimescale: 1_000_000), key: key) { [weak self] out in
            self?.queue.async {
                guard let self, gen == self.generation, let c = self.client else { return }
                guard let out else {
                    self.inFlight[n] = nil
                    if key { self.needKey = true }
                    self.waiting = true
                    self.queue.asyncAfter(deadline: .now() + 0.01) { self.pump() }
                    return
                }
                // [key flag][sequence, 4 bytes][H.264]
                var m = Data([out.key ? 1 : 0, UInt8(n >> 24), UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)])
                m.append(out.data)
                self.bytes += m.count
                c.send(binary: m)
            }
        }
    }

    /// Once the screen goes still, resend it a few times. The first two follow quickly to push out frames
    /// the tablet's decoder is holding; the rest let text sharpen up fully. While frames keep coming this
    /// only gets postponed, so nothing extra is sent during motion.
    private func scheduleRefinement() {
        if refine == nil {
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.setEventHandler { [weak self] in
                guard let self, self.refinements > 0, self.latest != nil else { return }
                if !self.waiting { self.refinements -= 1; self.waiting = true; self.repeating = true }
                self.pump()
            }
            refine = t; t.schedule(deadline: .distantFuture); t.resume()
        }
        refine?.schedule(deadline: refinements > 0 ? .now() + (refinements > 2 ? 0.022 : 0.08) : .distantFuture, leeway: .milliseconds(2))
    }

    /// Viewer messages: "r<seq>" received, "d<seq>" drawn, "k" needs a fresh start, "h" heartbeat,
    /// "b0"/"b1" Wi-Fi fallback unavailable/ready, and the touch messages described in Input.
    private func heard(_ t: String) {
        let now = CACurrentMediaTime()
        lastHeard = now
        switch t.first {
        case "r":
            guard let n = UInt32(t.dropFirst()), let at = inFlight.removeValue(forKey: n) else { return }
            lastAck = now
            adapt(now - at, now)
            pump()
        case "d": if let n = UInt32(t.dropFirst()), let at = undrawn.removeValue(forKey: n) { shown.append(now - at) }
        case "h": client?.send(text: "h")
        case "b": backup = t == "b1"
        case "M", "D", "G", "U", "S", "C": touch(t)
        case "k": inFlight = [:]; needKey = true; waiting = latest != nil; pump()
        case "s": if let f = logFile { fputs("   tablet: \(t.dropFirst().prefix(100))\n", f); fflush(f) }
        default: break
        }
    }

    private func touch(_ t: String) {
        guard touchEnabled else { return }
        if Input.allowed { askedTouch = false; return input.handle(t) }
        guard !askedTouch else { return }
        askedTouch = true
        client?.send(text: "nTo use touch, allow TabScreen under Accessibility on the Mac")
        onNeedsTouchPermission?()
    }

    private func adapt(_ delay: Double, _ now: Double) {
        delays.append(delay)
        var next = bitrate
        if delay > 0.09, now - lastRateChange > 0.4 { next = bitrate * 3 / 4 }
        else if delay < 0.04, now - lastRateChange > 1.5 { next = bitrate * 11 / 10 }
        next = min(max(next, bitrateRange.lowerBound), bitrateRange.upperBound)
        if next != bitrate { bitrate = next; lastRateChange = now; encoder?.setBitrate(next) }
    }

    private var lastReport = 0.0
    private func tick() {
        let now = CACurrentMediaTime()
        if client != nil, now - lastHeard > 4 { client?.close(); return }
        if input.isHolding, now - lastHeard > 1.5 { input.release() }
        // An acknowledgement went missing; do not stall on it.
        if !inFlight.isEmpty, now - lastAck > 0.5, now - lastSend > 0.5 { inFlight = [:] }
        pump()
        if now - lastReport >= 0.95 {
            let dt = now - lastReport; lastReport = now
            let ms = shown.isEmpty ? nil : shown.sorted()[shown.count / 2] * 1000
            if let ms {
                figures = String(format: "%@  ·  %.0f fps  ·  %.0f ms  ·  %.1f Mbit/s", ms < 110 ? "Fast" : ms < 180 ? "A little slow" : "Slow connection",
                                 Double(shown.count) / dt, ms, Double(bytes) * 8 / dt / 1e6)
            } else { figures = "Screen is still" }
            if let f = logFile, !shown.isEmpty {
                let s = shown.sorted(), d = delays.sorted()
                fputs(String(format: "fps %.1f  drawn p50 %.0f p95 %.0f max %.0f ms  received p50 %.0f ms  %.1f Mbit/s  target %.0f\n", Double(s.count) / dt,
                    s[s.count / 2] * 1000, s[s.count * 95 / 100] * 1000, s.last! * 1000, (d.isEmpty ? 0 : d[d.count / 2]) * 1000,
                    Double(bytes) * 8 / dt / 1e6, Double(bitrate) / 1e6), f)
                fflush(f)
            }
            undrawn = undrawn.filter { now - $0.value < 2 }
            delays = []; shown = []; bytes = 0
        }
    }
}
