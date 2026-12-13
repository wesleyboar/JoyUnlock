// JoyUnlock: gives a lone Joy-Con back its L, ZL, R, ZR and stick press.
//
// macOS's game controller framework shows a lone Joy-Con as a sideways controller and
// drops L, ZL, R, ZR and the stick press, so apps that read controllers through it (such
// as InputConfig) never see them. The Joy-Con still sends them in its raw HID reports.
// JoyUnlock reads those reports and holds a keypad key while each button is held; a
// remapper turns the keys into whatever those buttons should do.
//
// It acts only while exactly one Joy-Con is connected: with both, macOS joins them into
// a pair and passes these buttons on itself.
//
// Needs Input Monitoring (to read the Joy-Con) and Accessibility (to post keys).
// Usage: JoyUnlock [-v]   (-v prints every change)
import ApplicationServices
import CoreGraphics
import Foundation
import IOKit.hid

let verbose = CommandLine.arguments.contains("-v")
func log(_ s: String) {
    let t = ISO8601DateFormatter().string(from: Date())
    print("\(t) \(s)")
    fflush(stdout)
}

// Keypad keys that a keyboard without a number pad never sends. Not digits, which
// dictation and other apps may read. Listed in README.md; keep the two in step.
enum Button: String, CaseIterable {
    case l = "L", zl = "ZL", r = "R", zr = "ZR", lstick = "Left stick press", rstick = "Right stick press"
    var keyCode: CGKeyCode {  // macOS virtual key codes (kVK_ANSI_Keypad...)
        switch self {
        case .l: return 0x43       // keypad *
        case .zl: return 0x4B      // keypad /
        case .r: return 0x4E       // keypad -
        case .zr: return 0x45      // keypad +
        case .lstick: return 0x41  // keypad .
        case .rstick: return 0x51  // keypad =
        }
    }
}

let LEFT = 0x2006, RIGHT = 0x2007

// Which buttons a report holds. Report 0x3F (simple HID mode, what a lone Joy-Con sends):
// byte 2 bit 2 left stick, bit 3 right stick, bit 6 L or R, bit 7 ZL or ZR. Report 0x30
// (full mode), in case the driver switches: byte 3 R (6) ZR (7); byte 4 right stick (2)
// left stick (3); byte 5 L (6) ZL (7).
func held(_ b: [UInt8], product: Int) -> Set<Button> {
    var out = Set<Button>()
    func bit(_ i: Int, _ n: Int) -> Bool { i < b.count && b[i] & (1 << n) != 0 }
    switch b.first {
    case 0x3F:
        let left = product == LEFT
        if bit(2, 6) { out.insert(left ? .l : .r) }
        if bit(2, 7) { out.insert(left ? .zl : .zr) }
        if bit(2, 2) { out.insert(.lstick) }
        if bit(2, 3) { out.insert(.rstick) }
    case 0x30:
        if bit(5, 6) { out.insert(.l) }
        if bit(5, 7) { out.insert(.zl) }
        if bit(3, 6) { out.insert(.r) }
        if bit(3, 7) { out.insert(.zr) }
        if bit(4, 3) { out.insert(.lstick) }
        if bit(4, 2) { out.insert(.rstick) }
    default:
        return []
    }
    return out
}

let source = CGEventSource(stateID: .hidSystemState)
func post(_ button: Button, down: Bool) {
    let e = CGEvent(keyboardEventSource: source, virtualKey: button.keyCode, keyDown: down)
    e?.flags = []  // never carry a held modifier's flags into the keypad key
    e?.post(tap: .cghidEventTap)
    if verbose { log("\(button.rawValue) \(down ? "down" : "up")") }
}

var devices: [IOHIDDevice: Int] = [:]  // connected Joy-Cons -> product id
var down = Set<Button>()               // keys this helper holds now
var lastReport: [Int: Set<Button>] = [:]
var buffers: [UnsafeMutablePointer<UInt8>] = []

func isLone() -> Bool { Set(devices.values).count == 1 }

func releaseAll(_ why: String) {
    if down.isEmpty { return }
    for b in down { post(b, down: false) }
    down.removeAll()
    log("released all (\(why))")
}

let onReport: IOHIDReportCallback = { _, _, sender, _, _, report, length in
    guard let sender else { return }
    let dev = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
    guard let product = devices[dev] else { return }
    let now = held(Array(UnsafeBufferPointer(start: report, count: length)), product: product)
    if lastReport[product] == now { return }
    lastReport[product] = now
    guard isLone() else { return }
    for b in now.subtracting(down) { post(b, down: true) }
    for b in down.subtracting(now) { post(b, down: false) }
    down = now
}

let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
IOHIDManagerSetDeviceMatchingMultiple(mgr, [
    [kIOHIDVendorIDKey: 0x057E, kIOHIDProductIDKey: LEFT],
    [kIOHIDVendorIDKey: 0x057E, kIOHIDProductIDKey: RIGHT],
] as CFArray)

IOHIDManagerRegisterDeviceMatchingCallback(mgr, { _, _, _, dev in
    let product = IOHIDDeviceGetProperty(dev, kIOHIDProductIDKey as CFString) as? Int ?? 0
    devices[dev] = product
    let size = max((IOHIDDeviceGetProperty(dev, kIOHIDMaxInputReportSizeKey as CFString) as? Int) ?? 64, 64)
    let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
    buffers.append(buf)
    IOHIDDeviceRegisterInputReportCallback(dev, buf, size, onReport, nil)
    releaseAll("a Joy-Con connected")
    log("connected \(product == LEFT ? "Joy-Con (L)" : "Joy-Con (R)"); lone: \(isLone())")
}, nil)

IOHIDManagerRegisterDeviceRemovalCallback(mgr, { _, _, _, dev in
    if let product = devices.removeValue(forKey: dev) { lastReport[product] = nil }
    releaseAll("a Joy-Con disconnected")
    log("disconnected a Joy-Con; lone: \(isLone())")
}, nil)

IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
let r = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
if r != kIOReturnSuccess {
    log(String(format: "cannot open the Joy-Cons (0x%08x); grant Input Monitoring", r))
    exit(1)
}
// Ask once for each permission; macOS shows its prompt only the first time.
_ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
if !AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary) {
    log("not trusted for Accessibility; keys will not be posted until it is granted")
}
signal(SIGTERM) { _ in releaseAll("stopped"); exit(0) }
signal(SIGINT) { _ in releaseAll("stopped"); exit(0) }
log("running")
CFRunLoopRun()
