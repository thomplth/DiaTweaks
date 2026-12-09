import AppKit
import Foundation

struct Skipped: Error {
    let reason: String
}

struct BridgeFailure: Error, CustomStringConvertible {
    let description: String
}

final class Bridge {
    private let fd: Int32
    private var pending = Data()

    init(socketPath: String) throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw BridgeFailure(description: "socket path too long") }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes.map { UInt8(bitPattern: $0) }) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { throw BridgeFailure(description: "could not connect to \(socketPath): errno \(errno)") }
        var timeout = timeval(tv_sec: 15, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        self.fd = fd
    }

    deinit { close(fd) }

    private func send(_ data: Data) {
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if written <= 0 { return }
                offset += written
            }
        }
    }

    func call(_ method: String, _ params: [String: String] = [:]) throws -> [String: Any] {
        let id = UUID().uuidString
        var line = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params] as [String: Any])
        line.append(10)
        send(line)
        while true {
            let object = try JSONSerialization.jsonObject(with: try nextFrame()) as? [String: Any] ?? [:]
            if object["type"] as? String == "response", object["id"] as? String == id { return object }
        }
    }

    func rawResponse(_ method: String) throws -> Data {
        let id = UUID().uuidString
        send(Data("{\"id\":\"\(id)\",\"method\":\"\(method)\"}\n".utf8))
        while true {
            let frame = try nextFrame()
            let object = try JSONSerialization.jsonObject(with: frame) as? [String: Any]
            if object?["type"] as? String == "response", object?["id"] as? String == id { return frame }
        }
    }

    private func nextFrame() throws -> Data {
        while true {
            if let newline = pending.firstIndex(of: 10) {
                let frame = pending[pending.startIndex..<newline]
                pending.removeSubrange(pending.startIndex...newline)
                return Data(frame)
            }
            var buffer = [UInt8](repeating: 0, count: 65_536)
            let count = read(fd, &buffer, buffer.count)
            if count == 0 { throw BridgeFailure(description: "bridge closed the connection") }
            if count < 0 { throw BridgeFailure(description: errno == EAGAIN ? "bridge didn't reply within 15 s" : "read failed: errno \(errno)") }
            pending.append(contentsOf: buffer[0..<count])
        }
    }
}

final class Suite {
    let bridge: Bridge
    let profileID: String
    var failures = 0

    init(bridge: Bridge, profileID: String) {
        self.bridge = bridge
        self.profileID = profileID
    }

    func check(_ name: String, _ body: () throws -> Void) {
        do {
            try body()
            print("PASS: \(name)")
        } catch let skipped as Skipped {
            print("SKIP: \(name): \(skipped.reason)")
        } catch {
            failures += 1
            print("FAIL: \(name): \(error)")
        }
    }

    func ok(_ method: String, _ params: [String: String] = [:]) throws -> [String: Any] {
        var params = params
        params["profileId"] = params["profileId"] ?? profileID
        for attempt in 0..<50 {
            let reply = try bridge.call(method, params)
            if reply["ok"] as? Bool == true { return reply }
            let error = reply["error"] as? String ?? "?"
            if !error.hasPrefix("retryable:") || attempt == 49 { throw BridgeFailure(description: "\(method) failed: \(error)") }
            Thread.sleep(forTimeInterval: 0.2)
        }
        throw BridgeFailure(description: "\(method) never became ready")
    }

    func probeCookies() throws -> [String: [String: Any]] {
        let cookies = try ok("cookies", ["domains": "example.com"])["cookies"] as? [[String: Any]] ?? []
        return Dictionary(cookies.compactMap { cookie in
            (cookie["name"] as? String).flatMap { $0.hasPrefix("dp_e2e_") ? ($0, cookie) : nil }
        }, uniquingKeysWith: { first, _ in first })
    }

    func json(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }

    func visits(since: Double, limit: Int? = nil) throws -> (visits: [[String: Any]], more: Bool) {
        var params = ["since": String(since)]
        if let limit { params["limit"] = String(limit) }
        let reply = try ok("historySince", params)
        return (reply["visits"] as? [[String: Any]] ?? [], reply["more"] as? Bool ?? false)
    }
}

func expect(_ condition: Bool, _ message: @autoclosure () -> String) throws {
    if !condition { throw BridgeFailure(description: message()) }
}

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    print("usage: sync-bridge-session <socket> <profileId> [--expect-untrusted]")
    exit(2)
}
let bridge: Bridge
do { bridge = try Bridge(socketPath: arguments[1]) } catch { print("FAIL: \(error)"); exit(1) }
let suite = Suite(bridge: bridge, profileID: arguments[2])

if arguments.contains("--expect-untrusted") {
    suite.check("an unsigned client is refused cookies and history") {
        for method in ["cookies", "setCookies", "removeCookies", "historySince", "addHistory", "deleteHistory"] {
            let reply = try bridge.call(method, ["profileId": suite.profileID])
            try expect(reply["error"] as? String == "Untrusted client", "\(method) answered \(reply)")
        }
    }
    exit(suite.failures == 0 ? 0 : 1)
}

let now = Date().timeIntervalSince1970
let expires = (now + 3_600).rounded()
let cookies: [[String: Any]] = [
    ["name": "dp_e2e_domain", "value": "one", "domain": ".example.com", "path": "/", "hostOnly": false, "httpOnly": true,
     "secure": true, "session": false, "expires": expires, "sameSite": "lax"],
    ["name": "dp_e2e_host", "value": "two", "domain": "example.com", "path": "/sub", "hostOnly": true, "httpOnly": false,
     "secure": true, "session": false, "expires": expires, "sameSite": "strict"],
    ["name": "dp_e2e_session", "value": "three", "domain": ".example.com", "path": "/", "hostOnly": false, "httpOnly": false,
     "secure": true, "session": true, "expires": 0, "sameSite": "none"],
    ["name": "dp_e2e_insecure_none", "value": "four", "domain": ".example.com", "path": "/", "hostOnly": false, "httpOnly": false,
     "secure": false, "session": true, "expires": 0, "sameSite": "none"],
]
let removals = cookies.map { ["name": $0["name"]!, "domain": $0["domain"]!, "path": $0["path"]!, "secure": $0["secure"]!] }
defer { _ = try? suite.ok("removeCookies", ["cookies": suite.json(removals)]) }

suite.check("snapshots advertise sessionSharing") {
    let snapshot = try bridge.call("snapshot")["snapshot"] as? [String: Any]
    try expect((snapshot?["capabilities"] as? [String])?.contains("sessionSharing") == true, "capabilities: \(snapshot?["capabilities"] ?? "none")")
}

func closeFocusTabs() {
    guard let snapshot = try? bridge.call("snapshot")["snapshot"] as? [String: Any] else { return }
    for window in snapshot["windows"] as? [[String: Any]] ?? [] {
        for profile in window["profiles"] as? [[String: Any]] ?? [] {
            for tab in profile["tabs"] as? [[String: Any]] ?? [] where (tab["url"] as? String)?.contains("dp-e2e-focus") == true {
                _ = try? bridge.call("closeTab", ["windowId": window["windowId"] as? String ?? "", "tabId": tab["tabId"] as? String ?? "",
                                                  "isPinned": tab["isPinned"] as? Bool == true ? "1" : "0"])
            }
        }
    }
}
defer { closeFocusTabs() }

suite.check("openInProfile replies within five seconds even when Dia can't open a window") {
    let started = Date()
    let reply = try bridge.call("openInProfile", ["profileId": suite.profileID, "url": "https://example.com/dp-e2e-focus", "focus": "1"])
    try expect(reply["ok"] != nil, "no ok field in \(reply)")
    try expect(Date().timeIntervalSince(started) < 5, "took \(Date().timeIntervalSince(started)) s")
}

suite.check("snapshot flags are JSON booleans while Dia is frontmost") {
    var values: [Substring] = []
    for _ in 0..<20 {
        NSRunningApplication.runningApplications(withBundleIdentifier: "company.thebrowser.dia").first?.activate()
        Thread.sleep(forTimeInterval: 0.5)
        let raw = String(decoding: try bridge.rawResponse("snapshot"), as: UTF8.self)
        values = raw.components(separatedBy: "\"isFocused\":").dropFirst().map { $0.prefix(5) }
        if values.contains(where: { !$0.hasPrefix("false") }) { break }
    }
    if values.isEmpty { throw Skipped(reason: "Dia has no windows here, so there's no focus flag to check") }
    try expect(values.contains(where: { !$0.hasPrefix("false") }), "no window or tab was focused, so there was nothing to check")
    let numeric = values.filter { !$0.hasPrefix("true") && !$0.hasPrefix("false") }
    try expect(numeric.isEmpty, "isFocused sent as a number: \(numeric.first ?? "")")
}

suite.check("set cookies read back with every field intact") {
    _ = try suite.ok("setCookies", ["cookies": suite.json(cookies)])
    let stored = try suite.probeCookies()
    for cookie in cookies.prefix(3) {
        let name = cookie["name"] as! String
        guard let read = stored[name] else { throw BridgeFailure(description: "\(name) missing") }
        for field in ["value", "domain", "path", "hostOnly", "httpOnly", "secure", "session", "sameSite"] {
            try expect(read[field] as? NSObject == cookie[field] as? NSObject, "\(name).\(field) is \(read[field] ?? "nil"), expected \(cookie[field]!)")
        }
        let readExpiry = (read["expires"] as? NSNumber)?.doubleValue ?? -1, sentExpiry = (cookie["expires"] as! NSNumber).doubleValue
        try expect(abs(readExpiry - sentExpiry) < 1, "\(name).expires is \(readExpiry), expected \(sentExpiry)")
    }
}

suite.check("Dia drops SameSite=None cookies that aren't secure") {
    try expect(try suite.probeCookies()["dp_e2e_insecure_none"] == nil, "an insecure SameSite=None cookie was stored")
}

suite.check("the domains filter leaves out other sites") {
    let cookies = try suite.ok("cookies", ["domains": "example.com"])["cookies"] as? [[String: Any]] ?? []
    try expect(cookies.allSatisfy { ($0["domain"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: ".")).hasSuffix("example.com") },
               "a cookie outside example.com came back")
}

suite.check("removed cookies are gone") {
    _ = try suite.ok("removeCookies", ["cookies": suite.json(removals)])
    let left = try suite.probeCookies().keys.sorted()
    try expect(left.isEmpty, "left: \(left)")
}

let visitURL = "https://example.com/dp-e2e-\(UUID().uuidString.prefix(8))"
let visitTime = (now - 300).rounded() + 0.5
defer { _ = try? suite.ok("deleteHistory", ["urls": suite.json([visitURL, "https://example.com/dp-e2e-focus"])]) }

suite.check("added visits keep their title, time and originator") {
    _ = try suite.ok("addHistory", ["originator": "dia-search-ios",
                                    "visits": suite.json([["url": visitURL, "title": "DiaTweaks e2e", "visitTime": visitTime]])])
    let match = try suite.visits(since: visitTime - 1).visits.first { $0["url"] as? String == visitURL }
    try expect(match != nil, "visit not found")
    try expect(match?["title"] as? String == "DiaTweaks e2e", "title \(match?["title"] ?? "nil")")
    try expect(abs(((match?["visitTime"] as? NSNumber)?.doubleValue ?? 0) - visitTime) < 0.001, "visitTime \(match?["visitTime"] ?? "nil")")
    try expect(match?["originator"] as? String == "dia-search-ios", "originator \(match?["originator"] ?? "nil")")
}

suite.check("history pages oldest first and reports more at the limit") {
    let page = try suite.visits(since: 0, limit: 1)
    let all = try suite.visits(since: 0, limit: 1_000_000).visits
    try expect(page.visits.count == 1, "limit 1 returned \(page.visits.count)")
    try expect(page.more == (all.count > 1), "more is \(page.more) with \(all.count) visits")
    let times = all.compactMap { ($0["visitTime"] as? NSNumber)?.doubleValue }
    try expect(times == times.sorted(), "visits are not oldest first")
}

suite.check("deleted visits are gone") {
    _ = try suite.ok("deleteHistory", ["urls": suite.json([visitURL])])
    try expect(try suite.visits(since: visitTime - 1).visits.allSatisfy { $0["url"] as? String != visitURL }, "visit still present")
}

suite.check("an unknown profile is reported as loading, not as empty") {
    let reply = try bridge.call("cookies", ["profileId": "No Such Profile \(UUID().uuidString)"])
    try expect(reply["ok"] as? Bool == false, "unknown profile answered \(reply)")
}

print("\(suite.failures) failures")
exit(suite.failures == 0 ? 0 : 1)
