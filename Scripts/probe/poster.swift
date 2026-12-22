import AppKit
print("poster ax=\(AXIsProcessTrusted()) post=\(CGPreflightPostEventAccess())")
for key in [0, 2, 0, 7] { for st in [0x0A, 0x0B] {
  NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(st << 8)), timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: (key << 16) | (st << 8), data2: -1)?.cgEvent?.post(tap: .cghidEventTap); usleep(150_000) } }
