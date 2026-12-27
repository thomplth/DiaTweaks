import AppKit

let args = CommandLine.arguments
let dump = try! String(contentsOfFile: args[1], encoding: .utf8)

func center(ofRowTitled title: String) -> CGPoint {
    let pattern = #"win=(\d+) inWindow=\{\{([-\d.]+), ([-\d.]+)\}, \{([-\d.]+), ([-\d.]+)\}\}.* text=""# + NSRegularExpression.escapedPattern(for: title) + "\""
    let regex = try! NSRegularExpression(pattern: pattern)
    guard let match = regex.firstMatch(in: dump, range: NSRange(dump.startIndex..., in: dump)) else {
        fatalError("no sidebar row titled \(title)")
    }
    let n = (1...5).map { Double(dump[Range(match.range(at: $0), in: dump)!])! }
    let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(n[0])) as! [[String: Any]]
    let window = CGRect(dictionaryRepresentation: info[0][kCGWindowBounds as String] as! CFDictionary)!
    return CGPoint(x: window.minX + n[1] + n[3] / 2, y: window.maxY - n[2] - n[4] / 2)
}

func post(_ type: CGEventType, _ point: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!.post(tap: .cghidEventTap)
}

let from = center(ofRowTitled: args[2]), to = center(ofRowTitled: args[3])
post(.mouseMoved, from)
usleep(300_000)
post(.leftMouseDown, from)
usleep(150_000)
for step in 1...30 {
    let part = Double(step) / 30
    post(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part))
    usleep(16_000)
}
for step in 0..<50 {
    post(.leftMouseDragged, CGPoint(x: to.x + Double(step % 2), y: to.y))
    usleep(50_000)
}
let capture = try! Process.run(URL(fileURLWithPath: "/usr/sbin/screencapture"), arguments: ["-x", args[4]])
capture.waitUntilExit()
post(.leftMouseUp, to)
usleep(2_500_000)
