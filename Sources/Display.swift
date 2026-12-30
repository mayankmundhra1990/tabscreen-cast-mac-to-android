import CoreGraphics
import Foundation

/// A real extra monitor as far as macOS is concerned; it exists only while the object is alive.
final class ExtraDisplay {
    let pixelWidth: Int, pixelHeight: Int
    private let display: CGVirtualDisplay
    var id: CGDirectDisplayID { display.displayID }

    init?(pixelWidth w: Int, pixelHeight h: Int) {
        pixelWidth = w; pixelHeight = h
        let d = CGVirtualDisplayDescriptor()
        d.queue = .main
        d.name = "Samsung Tab"
        d.maxPixelsWide = UInt32(w * 3 / 2); d.maxPixelsHigh = UInt32(h * 3 / 2)
        d.sizeInMillimeters = CGSize(width: 237, height: 148)
        // Fixed ids let macOS remember where the user arranged this display.
        d.vendorID = 0x5453; d.productID = 0x0007; d.serialNum = UInt32(w)
        guard let v = CGVirtualDisplay(descriptor: d) else { return nil }
        display = v
        let s = CGVirtualDisplaySettings()
        s.hiDPI = 1
        // Retina modes: standard size, plus two that fit more on the screen.
        s.modes = [4, 5, 6].map { (k: Int) -> CGVirtualDisplayMode in
            let mw: Int = (w * k / 8) & ~1, mh: Int = (h * k / 8) & ~1
            return CGVirtualDisplayMode(width: UInt32(mw), height: UInt32(mh), refreshRate: 60)
        }
        guard v.apply(s), v.displayID != 0 else { return nil }
    }

    /// macOS can bring a new display up mirrored or non-Retina; correct both.
    func ensureExtendedAndSharp() {
        let mirrored = CGDisplayMirrorsDisplay(id) != kCGNullDirectDisplay
        let current = CGDisplayCopyDisplayMode(id)
        let sharp = current.map { $0.pixelWidth > $0.width } ?? false
        var wanted: CGDisplayMode?
        if !sharp {
            let opts = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
            let all = CGDisplayCopyAllDisplayModes(id, opts) as? [CGDisplayMode] ?? []
            wanted = all.first { $0.pixelWidth == pixelWidth && $0.width == pixelWidth / 2 }
        }
        guard mirrored || wanted != nil else { return }
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success else { return }
        if mirrored { CGConfigureDisplayMirrorOfDisplay(cfg, id, kCGNullDirectDisplay) }
        if let m = wanted { CGConfigureDisplayWithDisplayMode(cfg, id, m, nil) }
        CGCompleteDisplayConfiguration(cfg, .forSession)
    }
}
