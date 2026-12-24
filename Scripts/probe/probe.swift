import AppKit
import IOKit.pwr_mgt
import IOKit.hid
// Temporary: what a freshly installed app with NO privacy grants can do with media keys / idle time.
let mode = CommandLine.arguments.dropFirst().first ?? "monitor"
let logPath = "/tmp/probe-\(mode).log"
FileManager.default.createFile(atPath: logPath, contents: nil)
let fh = FileHandle(forWritingAtPath: logPath)!
func log(_ s: String) { fh.write(Data((s + "\n").utf8)) }
func describe(_ e: NSEvent?) -> String { guard let e else { return "nil" }
  return "type=\(e.type.rawValue) subtype=\(e.subtype.rawValue) key=\((e.data1 & 0xFFFF0000) >> 16) state=\((e.data1 & 0xFF00) >> 8)" }
func idle() -> String {
  let any = CGEventType(rawValue: ~0)!
  let c = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
  let h = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: any)
  let m = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
  let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
  let p = IORegistryEntryCreateCFProperty(svc, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
  let hid = Double((p as? NSNumber)?.uint64Value ?? 0) / 1e9
  return String(format: "combined=%.1f hid=%.1f moved=%.1f HIDIdleTime=%.1f", c, h, m, hid)
}
let cb: CGEventTapCallBack = { _, type, event, _ in
  log("TAP got \(type.rawValue) \(type.rawValue == 14 ? describe(NSEvent(cgEvent: event)) : "")")
  return Unmanaged.passUnretained(event) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
log("mode=\(mode) os=\(ProcessInfo.processInfo.operatingSystemVersionString) ax=\(AXIsProcessTrusted()) listen=\(CGPreflightListenEventAccess()) post=\(CGPreflightPostEventAccess())")
for s in ["kAXTrustedCheckOptionTargetBundleIdentifier", "kAXTrustedCheckTargetAllApplications"] {
  if let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), s) {
    log("\(s)=\(p.assumingMemoryBound(to: CFString.self).pointee)") } else { log("\(s) absent") } }
func tap(_ o: CGEventTapOptions, _ mask: CGEventMask, _ at: CGEventTapLocation = .cgSessionEventTap) {
  let t = CGEvent.tapCreate(tap: at, place: .headInsertEventTap, options: o, eventsOfInterest: mask, callback: cb, userInfo: nil)
  log("tapCreate=\(t != nil)")
  if let t { CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes); CGEvent.tapEnable(tap: t, enable: true); log("enabled=\(CGEvent.tapIsEnabled(tap: t))")
    DispatchQueue.main.asyncAfter(deadline: .now() + 12) { log("enabled at 12s=\(CGEvent.tapIsEnabled(tap: t))") } } }
var keep: Any?
switch mode {
case "monitor": keep = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined) { log("MONITOR got \(describe($0))") }; log("monitor=\(keep != nil)")
case "listen": tap(.listenOnly, 1 << 14)
case "listennone": tap(.listenOnly, 1 << 14)
case "consumenone": tap(.defaultTap, 1 << 14)
case "live":
  _ = CGRequestListenEventAccess()
  Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
    var made = false, on = false
    if let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: 1 << 14, callback: cb, userInfo: nil) {
      made = true; let src = CFMachPortCreateRunLoopSource(nil, t, 0)!; CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
      CGEvent.tapEnable(tap: t, enable: true); on = CGEvent.tapIsEnabled(tap: t); CFMachPortInvalidate(t) }
    log("live listen=\(CGPreflightListenEventAccess()) hid=\(IOHIDCheckAccess(kIOHIDRequestTypeListenEvent).rawValue) ax=\(AXIsProcessTrusted()) post=\(CGPreflightPostEventAccess()) listenTap=\(made)/\(on)") }
case "asklisten": log("request=\(CGRequestListenEventAccess())")
case "listenhid": tap(.listenOnly, 1 << 14, .cghidEventTap)
case "hid":
  log("hidaccess=\(IOHIDCheckAccess(kIOHIDRequestTypeListenEvent).rawValue)")
  let mgr = IOHIDManagerCreate(kCFAllocatorDefault, 0); keep = mgr
  IOHIDManagerSetDeviceMatching(mgr, [kIOHIDDeviceUsagePageKey: 0x0C, kIOHIDDeviceUsageKey: 1] as CFDictionary)
  IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
  log("hidopen=\(String(IOHIDManagerOpen(mgr, 0), radix: 16)) devices=\((IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>)?.count ?? 0)")
case "consume": tap(.defaultTap, 1 << 14)
case "listenkeys": tap(.listenOnly, (1 << 14) | (1 << 10))
case "idle":
  func step(_ name: String, _ f: @escaping () -> Void, _ at: Double) {
    DispatchQueue.main.asyncAfter(deadline: .now() + at) { log("before \(name): \(idle())"); f()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { log("after  \(name): \(idle())") } } }
  let loc = CGEvent(source: nil)?.location ?? .zero
  step("warp", { log("rc=\(CGWarpMouseCursorPosition(CGPoint(x: loc.x + 1, y: loc.y)).rawValue)") }, 4)
  step("moveCursorToPoint", { log("rc=\(CGDisplayMoveCursorToPoint(CGMainDisplayID(), CGPoint(x: 200, y: 200)).rawValue)") }, 8)
  step("declareUserActivity", { var id: IOPMAssertionID = 0; log("rc=\(IOPMAssertionDeclareUserActivity("probe" as CFString, kIOPMUserActiveLocal, &id))") }, 12)
  step("post", { CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: 210, y: 210), mouseButton: .left)?.post(tap: .cghidEventTap) }, 16)
default: break }
DispatchQueue.main.asyncAfter(deadline: .now() + (mode == "live" ? 34 : 20)) { log("done"); exit(0) }
app.run()
