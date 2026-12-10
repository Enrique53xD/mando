#if !APPSTORE  // CGVirtualDisplay is private API
import CoreGraphics
import Foundation

/// Extra display that exists only as long as this object does; macOS treats it as a connected monitor.
/// ScreenStreamer streams it like any other display.
enum VirtualDisplay {
    /// `width` and `height` in points (the iPad's); created in HiDPI (2x) so text looks sharp.
    static func make(name: String, width: Int, height: Int) -> CGVirtualDisplay? {
        let d = CGVirtualDisplayDescriptor()
        d.queue = .main
        d.name = name
        d.maxPixelsWide = UInt32(width * 2)
        d.maxPixelsHigh = UInt32(height * 2)
        // ~132 points per inch, like an iPad: macOS uses this for the default size of things.
        d.sizeInMillimeters = CGSize(width: Double(width) * 25.4 / 132, height: Double(height) * 25.4 / 132)
        d.vendorID = 0x4D52  // "MR"
        d.productID = 1
        d.serialNum = 1
        guard let display = CGVirtualDisplay(descriptor: d), display.displayID != 0 else { return nil }
        let s = CGVirtualDisplaySettings()
        s.hiDPI = 1
        s.modes = [CGVirtualDisplayMode(width: UInt(width), height: UInt(height), refreshRate: 60)]
        return display.apply(s) ? display : nil
    }
}
#endif
