import CoreGraphics
import Darwin
for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(CommandLine.arguments[1])!, keyDown: down)?.post(tap: .cghidEventTap); usleep(120_000) }
