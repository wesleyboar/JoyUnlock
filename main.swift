// JoyUnlock: gives a Joy-Con the buttons and gestures macOS and remappers lack.
//
// 1. Unlocked buttons. macOS's game controller framework shows a lone Joy-Con as a
//    sideways controller and drops L, ZL, R, ZR, the stick press, Capture and Home, so
//    apps that read controllers through it (such as InputConfig) never see them. The
//    Joy-Con still sends them in its raw HID reports. JoyUnlock reads those reports and
//    holds a key while each button is held; a remapper turns the keys into whatever those
//    buttons should do. It does this only while exactly one Joy-Con is connected: with
//    both, macOS joins them into a pair and passes these buttons on itself.
//
// 2. Modes (optional, from the config file). A mode is a state that a gesture on a group
//    of buttons starts; its type says how it ends. JoyUnlock taps one key when it starts
//    and another when it ends, and a remapper decides what the mode means.
//    Gesture: "double-tap-hold" (tap a button, then press the same one again within
//    withinMs and hold). Type: "sustain" (keeps going while the group is in use, and
//    ends once no button of the group has been held for timeoutMs). Modes work on the
//    pair and on a lone Joy-Con, and never hold back a press.
//
// Config: ~/Library/Application Support/JoyUnlock/config.json, or -c <path>. Without
// one, the default keys apply and there are no modes. See README.md.
//
// Needs Input Monitoring (to read the Joy-Con) and Accessibility (to post keys).
// Usage: JoyUnlock [-v] [-c config.json]   (-v logs every change)
import ApplicationServices
import CoreGraphics
import Foundation
import IOKit.hid

let args = CommandLine.arguments
let verbose = args.contains("-v")
func log(_ s: String) {
    let t = ISO8601DateFormatter().string(from: Date())
    print("\(t) \(s)")
    fflush(stdout)
}

enum Button: String, CaseIterable {
    case L, ZL, R, ZR, LStick, RStick, Capture, Home, A, B, X, Y
}
// The buttons macOS drops from a lone Joy-Con, which JoyUnlock holds a key for.
let unlockable: Set<Button> = [.L, .ZL, .R, .ZR, .LStick, .RStick, .Capture, .Home]

// Keys a config may name: keys a keyboard without a number pad never sends, and F13-F20.
// Not digits, which dictation and other apps may read. macOS virtual key codes.
let keyNames: [String: CGKeyCode] = [
    "keypad-*": 0x43, "keypad-/": 0x4B, "keypad--": 0x4E, "keypad-+": 0x45,
    "keypad-.": 0x41, "keypad-=": 0x51, "keypad-enter": 0x4C, "keypad-clear": 0x47,
    "f13": 0x69, "f14": 0x6B, "f15": 0x71, "f16": 0x6A,
    "f17": 0x40, "f18": 0x4F, "f19": 0x50, "f20": 0x5A,
]
let defaultKeys: [Button: String] = [
    .L: "keypad-*", .ZL: "keypad-/", .R: "keypad--", .ZR: "keypad-+",
    .LStick: "keypad-.", .RStick: "keypad-=", .Capture: "keypad-enter", .Home: "keypad-clear",
]

// MARK: Config

struct ModeConfig: Decodable {
    struct Start: Decodable { let gesture: String; let withinMs: Int? }
    struct Keys: Decodable { let start: String; let end: String }
    let name: String
    let buttons: [String]
    let start: Start
    let type: String
    let timeoutMs: Int?
    let keys: Keys
}
struct Config: Decodable {
    let keys: [String: String]?
    let modes: [ModeConfig]?
}

struct ConfigError: Error, CustomStringConvertible { let description: String }

func key(_ name: String) throws -> CGKeyCode {
    guard let k = keyNames[name.lowercased()] else {
        throw ConfigError(description: "unknown key \"\(name)\"; use one of \(keyNames.keys.sorted().joined(separator: " "))")
    }
    return k
}

func button(_ name: String) throws -> Button {
    guard let b = Button(rawValue: name) else {
        throw ConfigError(description: "unknown button \"\(name)\"; use one of \(Button.allCases.map(\.rawValue).joined(separator: " "))")
    }
    return b
}

let configPath: String = {
    if let i = args.firstIndex(of: "-c"), i + 1 < args.count { return args[i + 1] }
    return NSHomeDirectory() + "/Library/Application Support/JoyUnlock/config.json"
}()

var unlockKeys: [Button: CGKeyCode] = defaultKeys.mapValues { keyNames[$0]! }
var modes: [Mode] = []

func loadConfig() throws {
    guard FileManager.default.fileExists(atPath: configPath) else {
        log("no config at \(configPath); default keys, no modes")
        return
    }
    let c = try JSONDecoder().decode(Config.self, from: Data(contentsOf: URL(fileURLWithPath: configPath)))
    var keys = unlockKeys
    for (b, k) in c.keys ?? [:] {
        let btn = try button(b)
        guard unlockable.contains(btn) else { throw ConfigError(description: "\(b) is not an unlocked button") }
        keys[btn] = try key(k)
    }
    var ms: [Mode] = []
    for m in c.modes ?? [] {
        guard m.start.gesture == "double-tap-hold" else {
            throw ConfigError(description: "mode \(m.name): unknown gesture \"\(m.start.gesture)\"; use double-tap-hold")
        }
        guard m.type == "sustain" else {
            throw ConfigError(description: "mode \(m.name): unknown type \"\(m.type)\"; use sustain")
        }
        guard let timeout = m.timeoutMs, timeout > 0 else {
            throw ConfigError(description: "mode \(m.name): a sustain needs timeoutMs")
        }
        ms.append(Mode(name: m.name, buttons: Set(try m.buttons.map(button)),
                       withinMs: m.start.withinMs ?? 300, timeoutMs: timeout,
                       startKey: try key(m.keys.start), endKey: try key(m.keys.end)))
    }
    unlockKeys = keys
    modes = ms
    log("config \(configPath): \(ms.count) mode(s)")
}

// MARK: Posting keys

let source = CGEventSource(stateID: .hidSystemState)
func post(_ code: CGKeyCode, down: Bool) {
    let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
    e?.flags = []  // never carry a held modifier's flags into the key
    e?.post(tap: .cghidEventTap)
}
func tap(_ code: CGKeyCode) {
    post(code, down: true)
    post(code, down: false)
}

// MARK: Modes

func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

// A mode of type sustain (the only type so far).
final class Mode {
    let name: String, buttons: Set<Button>, withinMs: Double, timeoutMs: Int
    let startKey: CGKeyCode, endKey: CGKeyCode
    var active = false
    var held = Set<Button>()
    var pressedAt: [Button: Double] = [:]
    var lastTap: (button: Button, at: Double)?  // the last short press, when it was let go
    var generation = 0                          // cancels a pending end

    init(name: String, buttons: Set<Button>, withinMs: Int, timeoutMs: Int, startKey: CGKeyCode, endKey: CGKeyCode) {
        self.name = name; self.buttons = buttons; self.withinMs = Double(withinMs); self.timeoutMs = timeoutMs
        self.startKey = startKey; self.endKey = endKey
    }

    func update(_ all: Set<Button>) {
        let next = all.intersection(buttons)
        if next == held { return }
        let t = now()
        for b in next.subtracting(held) {
            if verbose { log("\(name): \(b.rawValue) down") }
            if !active, let last = lastTap, last.button == b, t - last.at <= withinMs {
                active = true
                tap(startKey)
                log("\(name) (sustain): on")
            }
            pressedAt[b] = t
        }
        for b in held.subtracting(next) {
            if verbose { log("\(name): \(b.rawValue) up") }
            if let p = pressedAt.removeValue(forKey: b), t - p <= withinMs { lastTap = (b, t) } else { lastTap = nil }
        }
        held = next
        generation += 1
        if active && held.isEmpty {
            let g = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(timeoutMs)) { [self] in
                if g == generation { stop("timeout \(timeoutMs) ms") }
            }
        }
    }

    func stop(_ why: String) {
        guard active else { return }
        active = false
        lastTap = nil
        tap(endKey)
        log("\(name) (sustain): off, \(why)")
    }
}

// MARK: Reading the Joy-Cons

let LEFT = 0x2006, RIGHT = 0x2007

// Which buttons a report holds.
// Report 0x3F (simple HID mode): byte 1 on the right Joy-Con: A (0), X (1), B (2), Y (3).
// Byte 2: left stick (2), right stick (3), Home (4), Capture (5), L or R (6), ZL or ZR (7).
// Report 0x30 (full mode): byte 3: Y (0), X (1), B (2), A (3), R (6), ZR (7); byte 4:
// right stick (2), left stick (3), Home (4), Capture (5); byte 5: L (6), ZL (7).
func held(_ b: [UInt8], product: Int) -> Set<Button> {
    var out = Set<Button>()
    func bit(_ i: Int, _ n: Int) -> Bool { i < b.count && b[i] & (1 << n) != 0 }
    switch b.first {
    case 0x3F:
        let left = product == LEFT
        if !left {
            if bit(1, 0) { out.insert(.A) }
            if bit(1, 1) { out.insert(.X) }
            if bit(1, 2) { out.insert(.B) }
            if bit(1, 3) { out.insert(.Y) }
        }
        if bit(2, 6) { out.insert(left ? .L : .R) }
        if bit(2, 7) { out.insert(left ? .ZL : .ZR) }
        if bit(2, 2) { out.insert(.LStick) }
        if bit(2, 3) { out.insert(.RStick) }
        if bit(2, 4) { out.insert(.Home) }
        if bit(2, 5) { out.insert(.Capture) }
    case 0x30:
        if bit(3, 0) { out.insert(.Y) }
        if bit(3, 1) { out.insert(.X) }
        if bit(3, 2) { out.insert(.B) }
        if bit(3, 3) { out.insert(.A) }
        if bit(3, 6) { out.insert(.R) }
        if bit(3, 7) { out.insert(.ZR) }
        if bit(4, 2) { out.insert(.RStick) }
        if bit(4, 3) { out.insert(.LStick) }
        if bit(4, 4) { out.insert(.Home) }
        if bit(4, 5) { out.insert(.Capture) }
        if bit(5, 6) { out.insert(.L) }
        if bit(5, 7) { out.insert(.ZL) }
    default:
        return []
    }
    return out
}

var devices: [IOHIDDevice: Int] = [:]  // connected Joy-Cons -> product id
var down = Set<Button>()               // unlocked buttons whose key JoyUnlock holds now
var lastReport: [Int: Set<Button>] = [:]
var buffers: [UnsafeMutablePointer<UInt8>] = []

func isLone() -> Bool { Set(devices.values).count == 1 }

func setDown(_ now: Set<Button>) {
    for b in now.subtracting(down) {
        post(unlockKeys[b]!, down: true)
        if verbose { log("\(b.rawValue) down") }
    }
    for b in down.subtracting(now) {
        post(unlockKeys[b]!, down: false)
        if verbose { log("\(b.rawValue) up") }
    }
    down = now
}

func releaseAll(_ why: String) {
    if down.isEmpty { return }
    setDown([])
    log("released all (\(why))")
}

func updateModes() {
    let all = lastReport.values.reduce(into: Set<Button>()) { $0.formUnion($1) }
    for m in modes { m.update(all) }
}

let onReport: IOHIDReportCallback = { _, _, sender, _, _, report, length in
    guard let sender else { return }
    let dev = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
    guard let product = devices[dev] else { return }
    let now = held(Array(UnsafeBufferPointer(start: report, count: length)), product: product)
    if lastReport[product] == now { return }
    lastReport[product] = now
    updateModes()
    if isLone() { setDown(now.intersection(unlockable)) }
}

do {
    try loadConfig()
} catch {
    log("config \(configPath) not used: \(error); default keys, no modes")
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
    updateModes()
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
func stopAll() {
    releaseAll("stopped")
    for m in modes { m.stop("stopped") }
}
signal(SIGTERM) { _ in stopAll(); exit(0) }
signal(SIGINT) { _ in stopAll(); exit(0) }
log("running")
CFRunLoopRun()
