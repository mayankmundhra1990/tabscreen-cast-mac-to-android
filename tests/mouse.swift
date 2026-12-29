// Prints pointer position, left button state and scroll/click events for N seconds.
import AppKit
setvbuf(stdout, nil, _IOLBF, 0); let secs = Double(CommandLine.arguments.dropFirst().first ?? "5")!, t0 = Date()
var last = ""
while Date().timeIntervalSince(t0) < secs {
    let p = CGEvent(source: nil)!.location, d = CGEventSource.buttonState(.combinedSessionState, button: .left), r = CGEventSource.buttonState(.combinedSessionState, button: .right)
    let s = "\(Int(p.x)),\(Int(p.y)) left=\(d) right=\(r) scrolls=\(CGEventSource.counterForEventType(.combinedSessionState, eventType: .scrollWheel))"
    if s != last { print(String(format: "%.2f ", Date().timeIntervalSince(t0)) + s); last = s }
    usleep(8000)
}
