import AppKit
import IOKit.pwr_mgt

// cstate-display <width> <height> <scale>
//
// Makes one virtual display, writes its number as JSON, and holds it until stdin closes. macOS has no public function for
// this, so it asks the Objective-C runtime for each class and method and stops with a sentence when one is missing.
// It is a program of its own because the display goes away with it, and because macOS tells the sizes of a new display
// only to a program with the event loop of AppKit.

func finish(_ problem: String) -> Never {
    say(["error": problem])
    exit(1)
}
func say(_ json: [String: Any]) {
    guard var line = try? JSONSerialization.data(withJSONObject: json) else { return }
    line.append(10)
    FileHandle.standardOutput.write(line)
}

/// One method of a private class, called only when its types are the ones we know.
func call<F>(_ object: AnyObject, _ name: String, _ types: [String], as: F.Type) -> F? {
    let selector = NSSelectorFromString(name)
    guard let method = class_getInstanceMethod(object_getClass(object), selector), let raw = method_getTypeEncoding(method) else { return nil }
    // The encoding has the sizes of the arguments between the types.
    let known = String(cString: raw).filter { !$0.isNumber }
    guard types.contains(known) else { return nil }
    return unsafeBitCast(method_getImplementation(method), to: F.self)
}
typealias SetNumber = @convention(c) (AnyObject, Selector, UInt32) -> Void
typealias SetObject = @convention(c) (AnyObject, Selector, AnyObject) -> Void
typealias SetBlock = @convention(c) (AnyObject, Selector, @convention(block) () -> Void) -> Void
typealias SetSize = @convention(c) (AnyObject, Selector, CGSize) -> Void
typealias SetPoint = @convention(c) (AnyObject, Selector, CGPoint) -> Void
typealias MakeWith = @convention(c) (AnyObject, Selector, AnyObject) -> Unmanaged<AnyObject>?
typealias MakeMode = @convention(c) (AnyObject, Selector, UInt32, UInt32, Double) -> Unmanaged<AnyObject>?
typealias Apply = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
typealias GetNumber = @convention(c) (AnyObject, Selector) -> UInt32

let missing = "This macOS has no virtual display that cState knows."
func new(_ name: String) -> AnyObject {
    guard let type = NSClassFromString(name) as? NSObject.Type else { finish(missing) }
    return type.init()
}
/// An object without `init`, for the classes that need their own.
func raw(_ name: String) -> AnyObject {
    guard let type = NSClassFromString(name), let made = class_createInstance(type, 0) as AnyObject? else { finish(missing) }
    return made
}
func set(_ object: AnyObject, _ name: String, _ value: UInt32) {
    guard let f = call(object, name, ["v@:I"], as: SetNumber.self) else { finish(missing) }
    f(object, NSSelectorFromString(name), value)
}
func set(_ object: AnyObject, _ name: String, _ value: AnyObject) {
    guard let f = call(object, name, ["v@:@"], as: SetObject.self) else { finish(missing) }
    f(object, NSSelectorFromString(name), value)
}
func set(_ object: AnyObject, _ name: String, _ x: Double, _ y: Double) {
    guard let f = call(object, name, ["v@:{CGPoint=dd}"], as: SetPoint.self) else { finish(missing) }
    f(object, NSSelectorFromString(name), CGPoint(x: x, y: y))
}

let numbers = CommandLine.arguments.dropFirst().compactMap { UInt32($0) }
guard numbers.count == 3, (200...4096).contains(numbers[0]), (200...4096).contains(numbers[1]), (1...2).contains(numbers[2]) else { finish("Usage: cstate-display <width> <height> <scale 1 or 2>") }
let (width, height, scale) = (numbers[0], numbers[1], numbers[2])

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

let descriptor = new("CGVirtualDisplayDescriptor")
set(descriptor, "setName:", "cState" as NSString)
set(descriptor, "setMaxPixelsWide:", width * scale)
set(descriptor, "setMaxPixelsHigh:", height * scale)
if let f = call(descriptor, "setSizeInMillimeters:", ["v@:{CGSize=dd}"], as: SetSize.self) {
    // 110 points for each inch, like the displays of Apple.
    f(descriptor, NSSelectorFromString("setSizeInMillimeters:"), CGSize(width: Double(width) / 110 * 25.4, height: Double(height) / 110 * 25.4))
} else { finish(missing) }
// Always the same numbers, so macOS knows the display again and keeps its settings. RemoteDesk.swift has them too.
set(descriptor, "setVendorID:", 0x6353)
set(descriptor, "setProductID:", 1)
set(descriptor, "setSerialNum:", 1)
set(descriptor, "setRedPrimary:", 0.64, 0.33)
set(descriptor, "setGreenPrimary:", 0.30, 0.60)
set(descriptor, "setBluePrimary:", 0.15, 0.06)
set(descriptor, "setWhitePoint:", 0.3127, 0.3290)
if let f = call(descriptor, "setQueue:", ["v@:@"], as: SetObject.self) { f(descriptor, NSSelectorFromString("setQueue:"), DispatchQueue.main) } else { set(descriptor, "setDispatchQueue:", DispatchQueue.main) }
if let f = call(descriptor, "setTerminationHandler:", ["v@:@?"], as: SetBlock.self) { f(descriptor, NSSelectorFromString("setTerminationHandler:")) { exit(0) } }

let empty = raw("CGVirtualDisplay")
guard let start = call(empty, "initWithDescriptor:", ["@@:@"], as: MakeWith.self), let display = start(empty, NSSelectorFromString("initWithDescriptor:"), descriptor)?.takeUnretainedValue() else { finish("macOS did not open a virtual display.") }
let emptyMode = raw("CGVirtualDisplayMode")
guard let makeMode = call(emptyMode, "initWithWidth:height:refreshRate:", ["@@:IId"], as: MakeMode.self), let mode = makeMode(emptyMode, NSSelectorFromString("initWithWidth:height:refreshRate:"), width, height, 60)?.takeUnretainedValue() else { finish(missing) }
let settings = new("CGVirtualDisplaySettings")
set(settings, "setHiDPI:", scale == 2 ? 1 : 0)
set(settings, "setModes:", [mode] as NSArray)
guard let apply = call(display, "applySettings:", ["B@:@", "c@:@"], as: Apply.self), apply(display, NSSelectorFromString("applySettings:"), settings),
      let number = call(display, "displayID", ["I@:"], as: GetNumber.self) else { finish("macOS refused this size.") }
let id = number(display, NSSelectorFromString("displayID"))
guard id != 0 else { finish("macOS did not open a virtual display.") }

/// macOS can start with the size at half the sharpness, so this picks the right one.
func pick() -> Bool {
    let all = CGDisplayCopyAllDisplayModes(id, [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as? [CGDisplayMode] ?? []
    func fits(_ mode: CGDisplayMode?) -> Bool { mode?.width == Int(width) && mode?.height == Int(height) && mode?.pixelWidth == Int(width * scale) }
    if fits(CGDisplayCopyDisplayMode(id)), CGDisplayBounds(id).width == CGFloat(width) { return true }
    var change: CGDisplayConfigRef?
    if let mode = all.first(where: fits), CGBeginDisplayConfiguration(&change) == .success {
        CGConfigureDisplayWithDisplayMode(change, id, mode, nil)
        CGCompleteDisplayConfiguration(change, .forSession)
    }
    return false
}
// macOS gives a new display its size only while the screens are on.
var awake = IOPMAssertionID(0)
let deadline = Date().addingTimeInterval(10)
var tries = 0
Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
    if tries % 10 == 0 { IOPMAssertionDeclareUserActivity("cState virtual desktop" as CFString, kIOPMUserActiveLocal, &awake) }
    tries += 1
    guard pick() else { if Date() > deadline { finish("The virtual display did not get its size.") }; return }
    timer.invalidate()
    say(["id": Int(id), "width": Int(width), "height": Int(height), "scale": Int(scale)])
}
// The other side closes stdin, or it ended.
Thread.detachNewThread {
    while !FileHandle.standardInput.availableData.isEmpty {}
    exit(0)
}
withExtendedLifetime(display) { app.run() }
