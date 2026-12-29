import Foundation
import CoreGraphics
import AppKit
import ScreenCaptureKit

func usage() -> Never {
    print("""
    usage: customres <width> <height> [--hidpi] [--mirror] [--hz N]

      customres 1280 1280            create a 1280x1280 virtual display
      customres 1280 1280 --mirror   ...and mirror your built-in screen to it
      customres 1280 1280 --monitor  ...or mirror your external monitor to it
      customres 1280 1280 --stretch  stretch it across your external monitor
      customres 1280 1280 --hidpi    treat 1280x1280 as points (2560x2560 pixels)

    Press Ctrl+C to remove the display and restore everything.
    """)
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2, let w = UInt32(args[0]), let h = UInt32(args[1]), w > 0, h > 0 else { usage() }
args.removeFirst(2)

var hidpi = false, mirror = false, useMonitor = false, stretch = false, stats = false, hz = 60.0
var i = 0
while i < args.count {
    switch args[i] {
    case "--hidpi": hidpi = true
    case "--mirror": mirror = true
    case "--monitor": mirror = true; useMonitor = true
    case "--stretch": stretch = true; useMonitor = true; mirror = false
    case "--stats": stats = true
    case "--hz":
        i += 1
        guard i < args.count, let v = Double(args[i]) else { usage() }
        hz = v
    default: usage()
    }
    i += 1
}

let scale: UInt32 = hidpi ? 2 : 1
let pxW = w * scale, pxH = h * scale

guard let desc = (CGVirtualDisplayDescriptor() as CGVirtualDisplayDescriptor?) else {
    print("Failed to create descriptor."); exit(2)
}
desc.name = "Custom \(w)x\(h)"
desc.maxPixelsWide = pxW
desc.maxPixelsHigh = pxH
desc.sizeInMillimeters = CGSize(width: Double(w) / 110.0 * 25.4, height: Double(h) / 110.0 * 25.4)
desc.productID = 0x1234
desc.vendorID = 0x3456
desc.serialNum = 0x0001
desc.queue = DispatchQueue.main
desc.terminationHandler = { _, _ in print("Virtual display terminated.") }

guard let display = (CGVirtualDisplay(descriptor: desc) as CGVirtualDisplay?) else {
    print("Failed to create virtual display."); exit(2)
}

guard let settings = (CGVirtualDisplaySettings() as CGVirtualDisplaySettings?),
      let mode = (CGVirtualDisplayMode(width: pxW, height: pxH, refreshRate: hz) as CGVirtualDisplayMode?) else {
    print("Failed to create settings."); exit(3)
}
settings.hiDPI = hidpi ? 1 : 0
settings.modes = [mode]
guard display.apply(settings) else {
    print("Failed to apply display settings."); exit(3)
}

let virtualID = display.displayID
print("Created virtual display (id \(virtualID)) at \(w)x\(h)\(hidpi ? " HiDPI" : "") @ \(hz)Hz")

var mirroredBuiltin: CGDirectDisplayID? = nil

func targetDisplayID() -> CGDirectDisplayID? {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    var count: UInt32 = 0
    CGGetOnlineDisplayList(16, &ids, &count)
    for id in ids.prefix(Int(count)) {
        print("  display \(id): builtin=\(CGDisplayIsBuiltin(id) != 0) mirrors=\(CGDisplayMirrorsDisplay(id))")
    }
    return ids.prefix(Int(count)).first {
        useMonitor ? (CGDisplayIsBuiltin($0) == 0 && $0 != virtualID) : CGDisplayIsBuiltin($0) != 0
    }
}

func setMirror(_ target: CGDirectDisplayID, of master: CGDirectDisplayID) {
    var cfg: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&cfg) == .success, let cfg else { return }
    CGConfigureDisplayMirrorOfDisplay(cfg, target, master)
    CGCompleteDisplayConfiguration(cfg, .forSession)
}

if mirror {
    // Give macOS a moment to register the new display.
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
        guard let builtin = targetDisplayID() else { print("Target display not found."); return }
        mirroredBuiltin = builtin
        setMirror(builtin, of: virtualID)
        print("Mirroring \(useMonitor ? "external monitor" : "built-in display") to the virtual one.")
    }
}

// Copies the virtual display into a fullscreen window on the real monitor,
// ignoring aspect ratio (Windows-style stretched resolution).
final class Stretcher: NSObject, SCStreamOutput {
    var capture: SCStream?
    var window: NSWindow?
    let layer = CALayer()
    // Frames get their own high-priority queue so the main thread can't delay them.
    let frameQueue = DispatchQueue(label: "customres.frames", qos: .userInteractive)
    var frames = 0, totalMs = 0.0, lastReport = CACurrentMediaTime()

    @MainActor
    func start(source: CGDirectDisplayID, target: CGDirectDisplayID,
               width: Int, height: Int, fps: Double) async throws {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let screen = NSScreen.screens.first(where: { ($0.deviceDescription[key] as? CGDirectDisplayID) == target }),
              let src = content.displays.first(where: { $0.displayID == source }) else {
            print("Could not find the screens to stretch."); exit(4)
        }

        let win = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.level = .screenSaver
        win.ignoresMouseEvents = true
        win.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        layer.contentsGravity = .resize
        layer.backgroundColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        win.contentView = view
        win.isOpaque = true
        win.hasShadow = false
        win.setFrame(screen.frame, display: true)
        win.orderFrontRegardless()
        window = win

        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps * 2))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = true
        config.queueDepth = 3

        let s = SCStream(filter: SCContentFilter(display: src, excludingWindows: []),
                         configuration: config, delegate: nil)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: frameQueue)
        try await s.startCapture()
        capture = s
        print("Stretching to the monitor.")
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pixels = buffer.imageBuffer,
              let surface = CVPixelBufferGetIOSurface(pixels)?.takeUnretainedValue() else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = surface
        CATransaction.commit()
        CATransaction.flush()
        if stats { report(buffer) }
    }

    // Prints frames per second and how old each frame is when we show it.
    func report(_ buffer: CMSampleBuffer) {
        guard let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]])?.first,
              let shown = info[.displayTime] as? UInt64 else { return }
        frames += 1
        totalMs += (CACurrentMediaTime() - CMClockMakeHostTimeFromSystemUnits(shown).seconds) * 1000
        let now = CACurrentMediaTime()
        if now - lastReport >= 2 {
            print(String(format: "  %.0f fps, %.1f ms behind",
                         Double(frames) / (now - lastReport), totalMs / Double(frames)))
            frames = 0; totalMs = 0; lastReport = now
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let stretcher = Stretcher()
// Ask macOS not to throttle this process while it is copying frames.
let activity = ProcessInfo.processInfo.beginActivity(
    options: [.userInitiated, .latencyCritical], reason: "Stretching the display")

if stretch {
    if !CGPreflightScreenCaptureAccess() {
        CGRequestScreenCaptureAccess()
        print("Allow Screen Recording for your terminal in System Settings, restart the terminal, then run again.")
        exit(5)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
        guard let monitor = targetDisplayID(), let builtin = builtinOrNil() else {
            print("Need the built-in screen on and the monitor connected."); exit(4)
        }
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success, let cfg else { exit(4) }
        // Unmirror everything, make the virtual screen the main one,
        // and put the monitor off its corner so the mouse rarely strays there.
        CGConfigureDisplayMirrorOfDisplay(cfg, monitor, kCGNullDirectDisplay)
        CGConfigureDisplayMirrorOfDisplay(cfg, builtin, kCGNullDirectDisplay)
        CGConfigureDisplayOrigin(cfg, virtualID, 0, 0)
        CGConfigureDisplayOrigin(cfg, monitor, Int32(w), Int32(h))
        CGConfigureDisplayOrigin(cfg, builtin, -Int32(CGDisplayPixelsWide(builtin)), 0)
        CGCompleteDisplayConfiguration(cfg, .forAppOnly)

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Task { @MainActor in
                do {
                    try await stretcher.start(source: virtualID, target: monitor,
                                              width: Int(pxW), height: Int(pxH), fps: hz)
                } catch {
                    print("Capture failed: \(error)"); exit(4)
                }
            }
        }
    }
}

func builtinOrNil() -> CGDirectDisplayID? {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    var count: UInt32 = 0
    CGGetOnlineDisplayList(16, &ids, &count)
    return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
}

signal(SIGINT, SIG_IGN)
let sig = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
sig.setEventHandler {
    if let b = mirroredBuiltin { setMirror(b, of: kCGNullDirectDisplay) }
    print("\nRestored. Bye.")
    exit(0)
}
sig.resume()

print("Running. Press Ctrl+C to quit.")
withExtendedLifetime(display) { app.run() }
