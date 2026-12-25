import CoreGraphics
import Foundation

// mouse <x> <y> [cmd] [right] — a real mouse click at a screen point.
//
// With `cmd` the Command key is pressed before the click and RELEASED after it. Setting
// the flag on the mouse event alone leaves the system believing Command is still held —
// every later click, in every app, then extends a selection (found the hard way).

let a = CommandLine.arguments
let p = CGPoint(x: Double(a[1])!, y: Double(a[2])!)
let right = a.contains("right"), cmd = a.contains("cmd")
let src = CGEventSource(stateID: .hidSystemState)
let commandKey: CGKeyCode = 55

func key(_ down: Bool) {
    let e = CGEvent(keyboardEventSource: src, virtualKey: commandKey, keyDown: down)!
    e.flags = down ? .maskCommand : []
    e.post(tap: .cghidEventTap)
    usleep(60_000)
}
func post(_ type: CGEventType, _ button: CGMouseButton) {
    let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: button)!
    e.flags = cmd ? .maskCommand : []
    e.post(tap: .cghidEventTap)
    usleep(60_000)
}

post(.mouseMoved, .left)
if cmd { key(true) }
defer { if cmd { key(false) } }
if right { post(.rightMouseDown, .right); post(.rightMouseUp, .right) }
else { post(.leftMouseDown, .left); post(.leftMouseUp, .left) }
