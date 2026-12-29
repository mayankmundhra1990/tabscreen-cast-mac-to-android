import AppKit

/// Turns touches on the tablet into mouse events on its display. Used only on the server queue.
final class Input {
    var display: CGDirectDisplayID = 0
    private var held: CGMouseButton?
    private var last = CGPoint.zero, downAt = 0.0, downPoint = CGPoint.zero, clicks: Int64 = 1
    private var restX = 0.0, restY = 0.0
    private let source = CGEventSource(stateID: .hidSystemState)

    static var allowed: Bool { CGPreflightPostEventAccess() }
    var isHolding: Bool { held != nil }

    /// M move, D button down, G drag, U button up, S scroll, C cancel. Positions are 0-65535 across the picture.
    func handle(_ t: String) {
        let n = t.dropFirst().split(separator: ",").compactMap { Int($0) }
        switch (t.first, n.count) {
        case ("M", 2): last = point(n[0], n[1]); mouse(.mouseMoved, .left)
        case ("D", 3):
            release()
            let b: CGMouseButton = n[0] == 1 ? .right : .left
            last = point(n[1], n[2])
            let now = CACurrentMediaTime()
            let again = now - downAt < NSEvent.doubleClickInterval && hypot(last.x - downPoint.x, last.y - downPoint.y) < 20
            clicks = again && b == .left ? clicks + 1 : 1
            downAt = now; downPoint = last; held = b
            mouse(b == .left ? .leftMouseDown : .rightMouseDown, b)
        case ("G", 2):
            guard let b = held else { return }
            last = point(n[0], n[1]); mouse(b == .left ? .leftMouseDragged : .rightMouseDragged, b)
        case ("U", 2): last = point(n[0], n[1]); release()
        case ("S", 2):
            let b = CGDisplayBounds(display)
            // Carry fractions of a point over to the next step, or slow scrolling would hardly move.
            func whole(_ v: Int, _ size: CGFloat, _ rest: inout Double) -> Int32 {
                rest += Double(min(max(v, -65535), 65535)) / 65535 * size
                let n = rest.rounded(.towardZero); rest -= n
                return Int32(n)
            }
            let dx = whole(n[0], b.width, &restX), dy = whole(n[1], b.height, &restY)
            guard dx != 0 || dy != 0 else { return }
            CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)?.post(tap: .cghidEventTap)
        case ("C", _): release()
        default: break
        }
    }

    /// Never leave a button stuck down, e.g. when the link drops in the middle of a drag.
    func release() {
        guard let b = held else { return }
        held = nil
        mouse(b == .left ? .leftMouseUp : .rightMouseUp, b)
    }

    private func point(_ x: Int, _ y: Int) -> CGPoint {
        let b = CGDisplayBounds(display)
        func at(_ v: Int, _ size: CGFloat) -> CGFloat { min(CGFloat(min(max(v, 0), 65535)) / 65535 * size, size - 1) }
        return CGPoint(x: b.minX + at(x, b.width), y: b.minY + at(y, b.height))
    }

    private func mouse(_ type: CGEventType, _ b: CGMouseButton) {
        let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: last, mouseButton: b)
        if type != .mouseMoved { e?.setIntegerValueField(.mouseEventClickState, value: clicks) }
        e?.post(tap: .cghidEventTap)
    }
}
