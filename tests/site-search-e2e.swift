import AppKit

let args = CommandLine.arguments
let pid = pid_t(args[1])!

func press(_ code: CGKeyCode, text: String? = nil, pause: useconds_t = 40_000) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
        if let text {
            let units = Array(text.utf16)
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        event.postToPid(pid)
        usleep(pause)
    }
}

func post(_ name: String, _ object: String) {
    DistributedNotificationCenter.default().postNotificationName(.init(name), object: object, userInfo: nil, deliverImmediately: true)
}

let keys: [String: CGKeyCode] = ["return": 36, "tab": 48, "delete": 51]
for step in args.dropFirst(2) {
    if step.hasPrefix("menu:") { post("com.diapatches.dev.menu", String(step.dropFirst(5))) }
    else if let code = keys[step] { press(code) }
    else if step.contains("+"), case let chord = step.split(separator: "+").compactMap({ keys[String($0)] }), chord.count > 1 { chord.forEach { press($0, pause: 3_000) } }
    else { step.forEach { press(0, text: String($0)) } }
    usleep(1_000_000)
}
