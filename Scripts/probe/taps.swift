import CoreGraphics
import Darwin
var n: UInt32 = 0
CGGetEventTapList(0, nil, &n)
var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(n) + 8)
_ = CGGetEventTapList(UInt32(taps.count), &taps, &n)
for t in taps.prefix(Int(n)) { var b = [CChar](repeating: 0, count: 4096); proc_pidpath(t.tappingProcess, &b, 4096)
  print("tap", String(cString: b), t.options == .listenOnly ? "listen" : "default", "mask", String(t.eventsOfInterest, radix: 16), "enabled", t.enabled) }
