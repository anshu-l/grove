import Foundation
import GroveCore

func unhex(_ s: String) -> Data {
    var d = Data(), i = s.startIndex
    while i < s.endIndex { let j = s.index(i, offsetBy: 2); d.append(UInt8(s[i..<j], radix: 16)!); i = j }
    return d
}
@MainActor func tempStore(_ epoch: String? = nil) throws -> (Store, URL) {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("grove-check-\(UUID().uuidString)")
    return (try Store(folder: u, device: "aaaaaaaa", epoch: epoch), u)
}

@MainActor func cryptoChecks() {
    let c = fixture("crypto")
    let v = Vault(secret: unhex(c["secretHex"].string!))
    equal(.string(v.space), c["space"], "space")
    equal(.string(v.bonjourID), c["bonjourId"], "bonjour id")
    equal(.string(v.secret.base64url), c["secret"], "secret text")
    for x in c["sealed"].array ?? [] {
        let plain = Data(x["plaintext"].string!.utf8), aad = x["aad"].string!
        equal(.string((try? v.seal(plain, aad, nonce: unhex(x["nonceHex"].string!))).map { String(decoding: $0, as: UTF8.self) } ?? ""), x["body"], "seal \(x["why"].text)")
        check((try? v.open(Data(x["body"].string!.utf8), aad)) == plain, "open \(x["why"].text)")
    }
    for x in c["mustFail"].array ?? [] { check((try? v.open(Data(x["body"].string!.utf8), x["aad"].string!)) == nil, "must fail: \(x["why"].text)") }
    let b = c["pair"]["build"]
    equal(.string(Vault(secret: unhex(b["secretHex"].string!)).pairLink(hosts: (b["hosts"].array ?? []).compactMap(\.string), port: b["port"].int!, name: b["name"].string!)), b["link"], "pair link")
}

@MainActor func brief(_ list: [Record]) -> JSON {
    list.count > 20 ? ["count": .of(list.count), "first": .string(list[0].id), "last": .string(list.last!.id)] : .array(list.map(\.json))
}

/// Plays the shared scripts with this Mac's store on one side and the recorded phone on the other.
@MainActor func syncScripts() throws {
    for s in fixture("sync")["scripts"].array ?? [] {
        let why = s["why"].string!
        var (mac, dir) = try tempStore("e1")
        var trash = [dir], backup: URL?, nextEpoch: String?
        var made: [String: [Record]] = [:]
        defer { trash.forEach { try? FileManager.default.removeItem(at: $0) } }
        for x in s["steps"].array ?? [] {
            switch x["do"].string! {
            case "write" where x["on"] == "mac":
                mac.edit(stamp: x["t"].string!) { $0.set(x["id"].string!, x["type"].string ?? "task", x["changes"].object!) }
            case "generate":
                let list = (1...x["count"].int!).map { i in Record(id: String(format: "g-%04d", i), type: "task", f: ["title": Field(v: .string("Task \(i)"), t: x["t"].string!)]) }
                if x["on"] == "mac" { for r in list { mac.edit(stamp: x["t"].string!) { $0.set(r.id, "task", ["title": r["title"]]) } } } else { made[x["on"].string!] = list }
            case "macLosesStore":
                (mac, dir) = try tempStore(x["epoch"].string!)
                trash.append(dir)
            case "macBackup":
                backup = FileManager.default.temporaryDirectory.appendingPathComponent("grove-check-\(UUID().uuidString)")
                try FileManager.default.copyItem(at: dir, to: backup!)
                trash.append(backup!)
            case "macRestoresBackup":
                mac = try Store(folder: backup!)
                nextEpoch = x["epoch"].string
            case "call" where x["lost"] != "request":
                let q = x["request"], since = q["since"].string!
                let sent = q["records"].array?.compactMap(Record.init(untrusted:)) ?? made[x["phone"].string!]!.filter { $0.id >= q["records"]["first"].string! && $0.id <= q["records"]["last"].string! }
                equal(.bool(sent.isEmpty && mac.quiet(since)), x["hold"], "\(why): hold")
                guard let r = mac.answer(since: since, records: sent, nextEpoch: nextEpoch) else { check(false, "\(why): no answer"); continue }
                equal(["records": brief(r.records), "cursor": .string(r.cursor), "more": .bool(r.more)], x["reply"], "\(why): reply")
            default: break
            }
        }
        let end = s["end"]["mac"]
        equal(brief(mac.records.values.sorted { $0.id < $1.id }), end["records"], "\(why): end")
        equal(.object(mac.conflicts.filter { !$0.value.isEmpty }.mapValues { .object(Dictionary(uniqueKeysWithValues: $0.map { ($0.field, ["v": $0.v, "t": .string($0.t)]) })) }), end["notes"], "\(why): notes")
        let kept = mac.records, seq = mac.seq
        mac = try Store(folder: nextEpoch == nil ? dir : backup!)
        check(mac.records == kept && mac.seq == seq, "\(why): the same after a restart")
    }
}

/// Plain bytes in, plain bytes out, with a time limit. Runs off the main thread.
func raw(_ port: Int, _ bytes: Data, close early: Bool = false, seconds: Int = 3) async -> Data? {
    await withCheckedContinuation { done in
        DispatchQueue.global().async {
            let s = socket(AF_INET, SOCK_STREAM, 0)
            defer { close(s) }
            var on: Int32 = 1, limit = timeval(tv_sec: seconds, tv_usec: 0)
            setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
            setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
            var a = sockaddr_in()
            a.sin_family = sa_family_t(AF_INET)
            a.sin_port = UInt16(port).bigEndian
            a.sin_addr.s_addr = inet_addr("127.0.0.1")
            let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            guard ok == 0 else { return done.resume(returning: nil) }
            var at = 0
            while at < bytes.count { let n = bytes.withUnsafeBytes { write(s, $0.baseAddress! + at, bytes.count - at) }; if n <= 0 { break }; at += n }
            if early { return done.resume(returning: Data()) }
            var out = Data(), buf = [UInt8](repeating: 0, count: 65536)
            while true { let n = read(s, &buf, buf.count); if n <= 0 { break }; out.append(contentsOf: buf[0..<n]) }
            done.resume(returning: out)
        }
    }
}
func post(_ path: String, _ body: Data, method: String = "POST") -> Data { Data("\(method) \(path) HTTP/1.1\r\nHost: x\r\nContent-Length: \(body.count)\r\n\r\n".utf8) + body }
func split(_ d: Data?) -> (status: Int, body: Data) {
    guard let d, let cut = d.range(of: Data("\r\n\r\n".utf8)) else { return (0, Data()) }
    return (Int(String(decoding: d.prefix(12).suffix(3), as: UTF8.self)) ?? 0, d[cut.upperBound...])
}
func memoryMB() -> Double {
    var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
    _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
    return Double(i.phys_footprint) / 1_048_576
}

@MainActor func until(_ seconds: Double = 5, _ ok: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while !ok() { if Date() > end { return false }; try? await Task.sleep(for: .milliseconds(10)) }
    return true
}

@MainActor func listening(_ store: Store, _ secret: Data) async -> (SyncServer, Int)? {
    let s = SyncServer(store: store)
    s.onNetwork = false
    store.onNews = { s.news() }
    s.start(secret)
    var port = 0
    guard await until(5, { if case .listening(let p) = s.reach { port = p; return true }; return false }) else { check(false, "the server did not start"); return nil }
    return (s, port)
}

@MainActor func networkChecks() async throws {
    let secret = unhex(fixture("crypto")["secretHex"].string!), vault = Vault(secret: secret)
    func ask(_ port: Int, _ q: JSON, seconds: Int = 5) async -> JSON? {
        let r = split(await raw(port, post("/v2/" + vault.space, try! vault.seal(q.data(), Vault.request)), seconds: seconds))
        return r.status == 200 ? (try? vault.open(r.body, Vault.reply(to: q["rid"].string!))).flatMap { try? JSON.parse($0) } : nil
    }

    // Raw calls from the shared file, each to a fresh Mac.
    for h in fixture("sync")["http"].array ?? [] {
        let (store, dir) = try tempStore("e1")
        defer { try? FileManager.default.removeItem(at: dir) }
        guard let (server, port) = await listening(store, secret) else { return }
        let r = split(await raw(port, post(h["path"].string!, Data(h["body"].string!.utf8), method: h["method"].string!)))
        equal(.of(r.status), h["status"], "http \(h["why"].text)")
        if let aad = h["replyAad"].string {
            var got = (try? vault.open(r.body, aad)).flatMap { try? JSON.parse($0) }?.object ?? [:]
            check(Instant.date(got.removeValue(forKey: "now")?.string) != nil, "the reply carries the time")
            equal(.object(got), h["reply"], "http reply")
        } else { check(r.body.isEmpty, "a refusal says nothing") }
        server.stop()
    }

    let (store, dir) = try tempStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    guard let (server, port) = await listening(store, secret) else { return }

    // A held call is answered the moment something changes here.
    _ = store.add([Draft(title: "One")])
    let first = await ask(port, ["rid": "a", "since": "", "records": [], "wait": 25, "hello": "bbbbbbbb", "name": "Test phone"])
    check(first?["records"].array?.count == 1, "first call brings the task")
    check(await until { server.phones["bbbbbbbb"]?.since == first?["cursor"].string }, "the Mac knows it was delivered")
    let began = Date()
    async let holding = ask(port, ["rid": "b", "since": first!["cursor"], "records": [], "wait": 25, "hello": "bbbbbbbb", "name": "Test phone"], seconds: 10)
    try await Task.sleep(for: .milliseconds(400))
    _ = store.add([Draft(title: "Two")])
    check(store.waiting(after: server.phones["bbbbbbbb"]!.since) == 1, "one change waiting")
    let second = await holding
    let took = Date().timeIntervalSince(began) - 0.4
    check(second?["records"].array?.first?["f"]["title"]["v"] == "Two" && took < 0.5, "held call answered at once (\(Int(took * 1000)) ms)")

    // A replay must not change what we believe about the phone.
    let place = server.phones["bbbbbbbb"]
    _ = await ask(port, ["rid": "a", "since": "", "records": [], "wait": 25, "hello": "bbbbbbbb", "name": "Someone"])
    check(server.phones["bbbbbbbb"] == place, "a replayed request changes no status")

    // Bad records are skipped, good ones kept.
    let bad: JSON = ["rid": "c", "since": "", "wait": 0, "hello": 7, "records": [
        1, ["id": "x"], ["id": "y", "type": "task", "f": ["title": ["v": "No stamp"]]], ["id": "z", "type": "task", "f": ["title": ["v": "Frozen clock", "t": "9999999999999-ffff-bbbbbbbb", "b": ""]]],
        ["id": "ok", "type": "task", "f": ["title": ["v": "Good", "t": "1766800000001-0000-bbbbbbbb", "b": ""], "future": ["v": ["x": 1], "t": "1766800000001-0000-bbbbbbbb", "b": ""]]]]]
    _ = await ask(port, bad)
    check(store.records["ok"]?["future"]["x"] == 1 && store.records["y"] == nil && store.records["z"] == nil, "bad records skipped, unknown fields kept")

    // Hostile traffic.
    let memory = memoryMB()
    server.limits.refusals = 100_000
    let good = "/v2/" + vault.space
    var junk: [(String, Data)] = [
        ("too large", Data("POST \(good) HTTP/1.1\r\nContent-Length: 2000001\r\n\r\n".utf8)), ("negative", Data("POST \(good) HTTP/1.1\r\nContent-Length: -5\r\n\r\n".utf8)),
        ("overflow", Data("POST \(good) HTTP/1.1\r\nContent-Length: 99999999999999999999\r\n\r\n".utf8)), ("two lengths", Data("POST \(good) HTTP/1.1\r\nContent-Length: 5\r\nContent-Length: 6\r\n\r\nhello!".utf8)),
        ("chunked", Data("POST \(good) HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n0\r\n\r\n".utf8)), ("no length", Data("POST \(good) HTTP/1.1\r\n\r\n".utf8)),
        ("endless head", Data("POST \(good) HTTP/1.1\r\nX: ".utf8) + Data(repeating: 97, count: 300_000)), ("only newlines", Data("\r\n\r\n\r\n".utf8)), ("path trick", post(good + "/../x", Data("x".utf8)))]
    for i in 0..<60 { junk.append(("random \(i)", Data((0..<(i * 37 + 1)).map { _ in UInt8.random(in: 0...255) }) + Data("\r\n\r\n".utf8))) }
    let deep = Data(("{\"rid\":\"d\",\"records\":" + String(repeating: "[", count: 100_000)).utf8)
    junk.append(("deep nesting", post(good, try vault.seal(deep, Vault.request))))
    for (why, bytes) in junk {
        let r = split(await raw(port, bytes, seconds: 2))
        check(r.status == 404 || r.status == 0, "refused: \(why), got \(r.status)")
        check(r.body.isEmpty, "\(why): empty answer")
    }
    // Many slow senders cannot lock out a real phone from another address, and are cut off.
    server.limits.readSeconds = 1
    for _ in 0..<40 { _ = await raw(port, Data("POST \(good) HT".utf8), close: true) }
    let big = post(good, Data(repeating: 65, count: 1_999_000))
    for _ in 0..<20 { _ = await raw(port, big) }
    let after = await ask(port, ["rid": "e", "since": "", "records": [], "wait": 0, "hello": "bbbbbbbb", "name": "Test phone"])
    check(after != nil, "still answers after hostile traffic")
    try await Task.sleep(for: .milliseconds(1500))
    let grown = memoryMB() - memory
    check(grown < 25, "memory stays level (grew \(String(format: "%.1f", grown)) MB)")
    server.limits.refusals = 5
    for _ in 0..<8 { _ = await raw(port, post("/", Data())) }
    check(await raw(port, post("/", Data()))?.isEmpty == true, "an address that keeps guessing is cut off")
    server.stop()

    try await phoneChecks()
}

/// The shared JS stand-in for the phone, over real sockets on 127.0.0.1.
@MainActor func phoneChecks() async throws {
    let script = folder.deletingLastPathComponent().appendingPathComponent("dev-phone.mjs")
    guard FileManager.default.fileExists(atPath: script.path) else { return check(false, "dev-phone.mjs is missing") }
    let (store, dir) = try tempStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    store.nowMs = { Int(Date().timeIntervalSince1970 * 1000) }
    let secret = Vault.newSecret()
    _ = store.add([Draft(title: "Written on the Mac while apart")])
    // The phone starts first, with the Mac unreachable, as it would on another network.
    guard let (early, port) = await listening(store, secret) else { return }
    early.stop()
    let link = Vault(secret: secret).pairLink(hosts: ["127.0.0.1"], port: port, name: "Check")
    func phone(_ args: String...) async -> String {
        await withCheckedContinuation { done in
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            p.arguments = ["node", script.path, link, "--state", dir.appendingPathComponent("phone.json").path] + args
            p.standardOutput = out
            p.standardError = out
            p.terminationHandler = { _ in done.resume(returning: String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)) }
            do { try p.run() } catch { done.resume(returning: "node did not start") }
        }
    }
    let away = await phone("add", "Written on the phone while apart tomorrow 6pm")
    check(away.contains("Not synced") && away.contains("1 change(s) waiting"), "apart: the phone keeps its change: \(away)")
    guard let (server, port2) = await listening(store, secret) else { return }
    check(port2 == port, "the Mac keeps its port (\(port), \(port2))")
    let home = await phone("sync")
    check(home.contains("Up to date") && home.contains("while apart"), "back together: \(home)")
    check(store.items.count == 2 && store.items.contains { $0.title == "Written on the phone while apart" && $0.start?.minute == 1080 }, "the Mac has the phone's task")
    check(await until { server.phones.values.first.map { store.waiting(after: $0.since) } == 0 }, "nothing waiting for the phone")
    _ = store.add([Draft(title: "Third")])
    check(server.phones.values.first.map { store.waiting(after: $0.since) } == 1, "one change waiting for the phone")
    // Both edit the same title apart.
    let id = store.items.first { $0.title == "Third" }!.id
    let shown = await phone("sync")
    let number = shown.split(separator: "\n").first { $0.contains(". Third") }.map { String($0.prefix { $0 != "." }) } ?? "?"
    server.stop()
    store.change(id, ["title": "Third, Mac"])
    try await Task.sleep(for: .milliseconds(20))
    _ = await phone("rename", number, "Third, phone")
    guard let (last, _) = await listening(store, secret) else { return }
    _ = await phone("sync")
    check(store.item(id)?.title == "Third, phone" && store.conflicts[id]?.first?.v == "Third, Mac", "both renamed: the later wins, the other is kept as a note")
    let bulk = await phone("fill", "450")
    check(store.items.count == 453, "450 tasks arrive, now \(store.items.count): \(bulk.prefix(80))")
    last.stop()
}
