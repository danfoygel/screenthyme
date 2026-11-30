// MirrorSwipe: scrolls the macOS iPhone Mirroring window, which ignores plain scroll-wheel events and mouse drags.
// It sends a two-finger trackpad scroll as a real trackpad does (after mirroir-mcp's CGEventInput.swipe): a zero-delta
// may-begin, began and changed frames in pixel units with the trackpad's fields, then a zero-delta ended.
// Needs Accessibility (System Settings › Privacy & Security › Accessibility). Run it through `open` so it is its own
// responsible process:
//   open -W -g --stdout <file> -a MirrorSwipe --args check            # permissions; asks for them if missing
//   open -W -g --stdout <file> -a MirrorSwipe --args status           # the same, without asking
//   open -W -g --stdout <file> -a MirrorSwipe --args <dy> [x y] [hid] # dy in points; negative scrolls down
//   open -W -g --stdout <file> -a MirrorSwipe --args tap x y          # a click, to check events arrive
// x, y are points from the mirroring window's top-left (default: its middle). "hid" posts through the HID tap
// (brings iPhone Mirroring to the front for the swipe and moves the pointer) instead of to iPhone Mirroring's process.
// mirror-swipe (beside this file) runs it the way that works: iPhone Mirroring in front, through the HID tap.
// Build and install: Tools/MirrorSwipe/build.sh
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import IOKit

let args = Array(CommandLine.arguments.dropFirst())
func finish(_ message: String, _ code: Int32 = 0) -> Never { print(message); fflush(stdout); exit(code) }

if args.first == "status" { finish("accessibility: \(AXIsProcessTrusted()), post events: \(CGPreflightPostEventAccess())") }
if args.first == "check" || args.isEmpty {
    let trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    let post = CGPreflightPostEventAccess() || CGRequestPostEventAccess()
    finish("accessibility: \(trusted), post events: \(post)")
}
guard CGPreflightPostEventAccess() else { finish("no permission to post events: run `check`, then allow MirrorSwipe in Accessibility", 2) }
guard let dy = args[0] == "tap" ? 0 : Double(args[0]) else { finish("usage: <dy> [x y] [hid]", 1) }
let viaHID = args.contains("hid")
let numbers = args.dropFirst().compactMap(Double.init)

guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.ScreenContinuity").first
else { finish("iPhone Mirroring isn't running", 1) }
let pid = app.processIdentifier
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
func bounds(_ w: [String: Any]) -> CGRect {
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
    return CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
}
guard let window = windows.filter({ ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 })
        .max(by: { bounds($0).height < bounds($1).height }) else { finish("no iPhone Mirroring window on screen", 1) }
let frame = bounds(window)
let at = numbers.count >= 2 ? CGPoint(x: frame.minX + numbers[0], y: frame.minY + numbers[1])
                            : CGPoint(x: frame.midX, y: frame.midY)

func senderID() -> UInt64? {
    for name in ["AppleMultitouchDevice", "AppleHIDKeyboardEventDriverV2", "IOHIDEventService"] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(name))
        guard service != IO_OBJECT_NULL else { continue }
        defer { IOObjectRelease(service) }
        var id: UInt64 = 0
        if IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS { return id }
    }
    return nil
}
let sender = senderID()
func field(_ raw: UInt32) -> CGEventField { CGEventField(rawValue: raw)! }
let pointsPerLine = 10.2

func scrollEvent(_ points: Int32, phase: Int64, velocity: Double = 0) -> CGEvent {
    let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: points, wheel2: 0, wheel3: 0)!
    e.location = at
    e.flags = []
    e.setIntegerValueField(field(88), value: 1)                       // continuous
    e.setIntegerValueField(field(45), value: 1)                       // continuous gesture
    e.setIntegerValueField(field(137), value: 1)                      // trackpad origin
    if let sender { e.setIntegerValueField(field(87), value: Int64(bitPattern: sender)) }
    e.setIntegerValueField(field(169), value: Int64(mach_absolute_time()))
    e.setIntegerValueField(field(173), value: 0)                      // momentum stage
    let whole = Int64((Double(points) / pointsPerLine).rounded(.towardZero))
    e.setIntegerValueField(field(11), value: whole == 0 && abs(points) >= 5 ? (points < 0 ? -1 : 1) : whole)
    e.setIntegerValueField(field(93), value: Int64(Double(points) / pointsPerLine * 65536))
    e.setDoubleValueField(field(176), value: -Double(points) / pointsPerLine)
    e.setDoubleValueField(field(178), value: -velocity)                // point velocity
    e.setIntegerValueField(field(99), value: phase)                   // scroll phase
    e.setIntegerValueField(field(123), value: 0)                      // momentum phase
    e.setIntegerValueField(field(96), value: Int64(points))           // point delta: last, the line delta resets it
    return e
}
func send(_ e: CGEvent) { viaHID ? e.post(tap: .cghidEventTap) : e.postToPid(pid) }

if args[0] == "tap" {
    // A click through the HID tap at x, y (points from the window's top-left): checks that posted events arrive.
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(80_000)
    }
    finish("tapped \(Int(at.x)),\(Int(at.y))")
}
// A HID scroll goes to the front window under the pointer: bring the mirror forward, and the app that was in front back after.
let previous = NSWorkspace.shared.frontmostApplication
if viaHID {
    app.activate()
    usleep(400_000)
    CGWarpMouseCursorPosition(at)
    usleep(100_000)
}
if let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: at, mouseButton: .left) {
    send(move); usleep(50_000)
}
send(scrollEvent(0, phase: 128)); usleep(100_000)                    // may begin
// A drag, as mirroir-mcp's SwipeGestureProfile plans one: no faster than 140 pt/s, 16 ms frames, deltas 1.6× the
// distance, each frame reporting a velocity 1.75× its delta. Faster drags overshoot; flicks need a momentum tail.
let frames = max(5, Int((abs(dy) / 140 * 1000).rounded(.up)) / 16)
let total = dy * 1.6
var sent = 0.0
for i in 0..<frames {
    let step = Int32((total * Double(i + 1) / Double(frames)).rounded() - sent)
    sent += Double(step)
    send(scrollEvent(step, phase: i == 0 ? 1 : 2, velocity: Double(step) * 1.75))
    usleep(16_000)
}
send(scrollEvent(0, phase: 4))                                        // ended
usleep(50_000)
if viaHID, let previous, previous != app { usleep(300_000); previous.activate() }
finish("swiped \(Int(dy)) pt at \(Int(at.x)),\(Int(at.y)) via \(viaHID ? "HID" : "pid \(pid)")")
