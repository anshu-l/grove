import Foundation
import Network

/// The listening half of same-Wi-Fi sync: one sealed POST, answered at once or held until something changes.
///
/// Everything that arrives is treated as hostile. Path and method are checked before a body is read, sizes, counts and
/// times are capped, and every refusal looks the same.
@MainActor
public final class SyncServer {
    public struct Limits: Sendable {
        public var head = 8_192, body = 2_000_000, connections = 32, perAddress = 8, refusals = 30
        public var readSeconds = 10.0, refusalWindow = 60.0, wait = 25.0
        public init() {}
    }
    public enum Reach: Equatable, Sendable { case off, starting, listening(port: Int), failed(String) }

    /// One phone that has called with the right key.
    public struct Phone: Equatable, Sendable {
        public var name: String
        /// The last place it is known to have reached.
        public var since: String
        public var seen: Date
    }

    public private(set) var reach = Reach.off { didSet { if reach != oldValue { onStatus() } } }
    public private(set) var phones: [String: Phone] = [:]
    public var onStatus: () -> Void = {}
    /// False binds to 127.0.0.1 without Bonjour, so tests never touch the network or raise a prompt.
    public var onNetwork = true
    public var limits = Limits()

    private let store: Store
    private var vault: Vault?
    public var secret: Data? { vault?.secret }
    private var listener: NWListener?
    private var calls: [ObjectIdentifier: Call] = [:]
    private var held: [String: Call] = [:]
    private var refusals: [String: (since: TimeInterval, n: Int)] = [:]
    private var rids: [String] = [], ridSet: Set<String> = []
    private var retry: DispatchWorkItem?
    private var delay = 1.0, busy = 0
    private var monitor: NWPathMonitor?
    private var network: String?
    private var phonesSaved = Date.distantPast

    public init(store: Store) {
        self.store = store
        for (id, p) in (store.meta("phones").flatMap { try? JSON.parse(Data($0.utf8)) })?.object ?? [:] {
            phones[id] = Phone(name: p["name"].string ?? "Phone", since: p["since"].string ?? "", seen: Instant.date(p["seen"].string) ?? .distantPast)
        }
    }

    // MARK: Control

    public func start(_ secret: Data) {
        stop()
        vault = Vault(secret: secret)
        listen()
        guard onNetwork else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] p in
            let now = "\(p.status) " + p.availableInterfaces.map(\.name).joined(separator: ",") + SyncServer.addresses().joined(separator: ",")
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.moved(now) } }
        }
        m.start(queue: .global(qos: .utility))
        monitor = m
    }

    public func stop() {
        retry?.cancel()
        monitor?.cancel()
        listener?.cancel()
        for c in Array(calls.values) { c.end() }
        (retry, monitor, listener, vault, network) = (nil, nil, nil, nil, nil)
        held = [:]
        reach = .off
    }

    /// Announce again after sleep or on another network, so phones find us at once.
    public func refresh() { if vault != nil { delay = 1; listen() } }

    private func moved(_ now: String) {
        defer { network = now }
        if network != nil, network != now { refresh() }
    }

    public func forgetPhones() { phones = [:]; store.setMeta("phones", nil); onStatus() }

    /// Something changed here: every phone that is holding the line gets its answer now.
    public func news() {
        let waiting = held.values
        held = [:]
        for c in waiting { c.answer() }
        if !phones.isEmpty { onStatus() }
    }

    // MARK: Listening

    private func listen() {
        guard let vault else { return }
        retry?.cancel()
        listener?.cancel()
        listener = nil
        let port = store.meta("port").flatMap(UInt16.init).flatMap(NWEndpoint.Port.init(rawValue:)) ?? .any
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 20
        let p = NWParameters(tls: nil, tcp: tcp)
        p.allowLocalEndpointReuse = true
        p.includePeerToPeer = false
        if !onNetwork { p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port) }
        guard let l = onNetwork ? try? NWListener(using: p, on: port) : try? NWListener(using: p) else { return failed("Grove could not start listening for your phone. It tries again by itself.") }
        if onNetwork {
            // The name is visible to everyone on the Wi-Fi, so it says nothing about the owner.
            var txt = NWTXTRecord()
            txt["id"] = vault.bonjourID
            txt["v"] = "2"
            l.service = NWListener.Service(name: "Grove \(vault.bonjourID.prefix(4))", type: "_grove._tcp", txtRecord: txt)
        }
        l.newConnectionLimit = NWListener.InfiniteConnectionLimit
        l.stateUpdateHandler = { [weak self, weak l] s in
            MainActor.assumeIsolated {
                guard let self, let l, l === self.listener else { return }
                switch s {
                case .ready:
                    (self.delay, self.busy) = (1, 0)
                    if let n = l.port?.rawValue { self.store.setMeta("port", String(n)); self.reach = .listening(port: Int(n)) }
                case .failed(let e), .waiting(let e):
                    if case .posix(.EADDRINUSE) = e { self.failed(nil) } else { self.failed(SyncServer.plain(e)) }
                default: break
                }
            }
        }
        l.newConnectionHandler = { [weak self] c in MainActor.assumeIsolated { self?.accept(c) } }
        listener = l
        if case .listening = reach {} else { reach = .starting }
        l.start(queue: .main)
    }

    /// What went wrong and what to do, in words for a person.
    public nonisolated static func plain(_ e: NWError) -> String {
        switch e {
        case .dns(-65570), .posix(.EPERM), .posix(.EACCES): // -65570: the person said no to the local network question
            return "macOS does not let Grove use your local network. Allow it in System Settings, Privacy & Security, Local Network."
        case .dns: return "Your phone cannot find this Mac right now. Grove tries again by itself. If this stays, turn Wi-Fi off and on."
        case .posix(.ENETDOWN), .posix(.ENETUNREACH), .posix(.EADDRNOTAVAIL), .posix(.EHOSTUNREACH): return "This Mac is not on a network. Sync starts again when it is."
        default: return "Grove could not start listening for your phone. It tries again by itself."
        }
    }

    /// `why` nil: the port is taken. Often only by our own last listener, so ask a few times before moving.
    private func failed(_ why: String?) {
        listener?.cancel()
        listener = nil
        var pause = delay
        if let why {
            reach = .failed(why)
            delay = min(delay * 2, 300)
        } else {
            busy += 1
            pause = 0.15
            if busy > 8 { busy = 0; store.setMeta("port", nil) }
        }
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.listen() } }
        retry = w
        DispatchQueue.main.asyncAfter(deadline: .now() + pause, execute: w)
    }

    private func accept(_ c: NWConnection) {
        let from: String
        if case .hostPort(let h, _) = c.endpoint { from = "\(h)" } else { from = "?" }
        if calls.count >= limits.connections || calls.values.filter({ $0.from == from }).count >= limits.perAddress || slowed(from) { return c.forceCancel() }
        let call = Call(c, from, self)
        calls[ObjectIdentifier(call)] = call
        call.begin()
    }

    private func slowed(_ from: String) -> Bool { refusals[from].map { $0.n >= limits.refusals && ProcessInfo.processInfo.systemUptime - $0.since < limits.refusalWindow } ?? false }

    fileprivate func refused(_ from: String) {
        let now = ProcessInfo.processInfo.systemUptime
        if refusals.count > 500 { refusals = [:] }
        if let r = refusals[from], now - r.since < limits.refusalWindow { refusals[from] = (r.since, r.n + 1) } else { refusals[from] = (now, 1) }
    }

    fileprivate func ended(_ c: Call) {
        calls[ObjectIdentifier(c)] = nil
        if held[c.phone] === c { held[c.phone] = nil }
    }

    // MARK: One call

    fileprivate func opens(_ path: Substring) -> Bool { vault.map { path == "/v2/" + $0.space } ?? false }

    /// Reads a request. False means refuse.
    fileprivate func handle(_ body: Data, _ c: Call) -> Bool {
        guard let vault, let plain = try? vault.open(body, Vault.request), let ask = try? JSON.parse(plain),
              let rid = ask["rid"].string, !rid.isEmpty, rid.utf16.count <= 100 else { return false }
        c.rid = rid
        c.since = ask["since"].string ?? ""
        c.records = (ask["records"].array ?? []).prefix(Store.page).compactMap(Record.init(untrusted:))
        c.name = clean(ask["name"].string ?? "")
        c.phone = clean(ask["hello"].string ?? ask["name"].string ?? "")
        c.again = ridSet.contains(rid)
        if !c.again {
            rids.append(rid)
            ridSet.insert(rid)
            if rids.count > 2000 { ridSet.subtract(rids.prefix(1000)); rids.removeFirst(1000) }
            // One held call per phone: the new one ends the older.
            if let old = held.removeValue(forKey: c.phone) { old.answer() }
            let wait = min(max(ask["wait"].double ?? 0, 0), limits.wait)
            if wait > 0, c.records.isEmpty, store.quiet(c.since) {
                met(c, c.since)
                held[c.phone] = c
                c.hold(wait)
                return true
            }
        }
        c.answer()
        return true
    }

    /// Runs the transaction and seals the reply. Nil drops the connection, so the phone keeps its changes and tries again.
    fileprivate func reply(_ c: Call) -> Data? {
        guard let vault, let r = store.answer(since: c.since, records: c.records) else { return nil }
        if !c.again { met(c, c.since) }
        c.cursor = r.cursor
        let j: JSON = ["records": .array(r.records.map(\.json)), "cursor": .string(r.cursor), "more": .bool(r.more), "now": .string(Instant.text(Date()))]
        // Other phones that are holding the line want this too.
        if r.changed { DispatchQueue.main.async { MainActor.assumeIsolated { self.news() } } }
        return try? vault.seal(j.data(), Vault.reply(to: c.rid))
    }

    /// The phone read the whole answer and closed, so it has what was in it.
    fileprivate func delivered(_ c: Call) { if !c.again { met(c, c.cursor) } }

    private func met(_ c: Call, _ since: String) {
        guard !c.phone.isEmpty else { return }
        let old = phones[c.phone]
        var place = since
        // Never move a phone back inside one epoch; a new or empty place counts only for a phone we do not know.
        if let old, store.position(old.since) > store.position(since) { place = old.since }
        phones[c.phone] = Phone(name: c.name.isEmpty ? "Phone" : c.name, since: place, seen: Date())
        if phones.count > 8, let oldest = phones.min(by: { $0.value.seen < $1.value.seen }) { phones[oldest.key] = nil }
        if old?.since != place || old?.name != phones[c.phone]?.name || Date().timeIntervalSince(phonesSaved) > 300 {
            phonesSaved = Date()
            store.setMeta("phones", JSON.object(phones.mapValues { ["name": .string($0.name), "since": .string($0.since), "seen": .string(Instant.text($0.seen))] }).text)
        }
        onStatus()
    }

    private func clean(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.lazy.filter { ![.control, .format].contains($0.properties.generalCategory) }.prefix(64))).trimmingCharacters(in: .whitespaces)
    }

    // MARK: Addresses for the QR code

    /// Private IPv4 addresses of this Mac, Wi-Fi first.
    public nonisolated static func addresses() -> [String] {
        var list: [(String, String)] = [], first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        for i in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let i, let a = i.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), i.pointee.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            let name = String(cString: i.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(a, socklen_t(a.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: text), p = ip.split(separator: ".").compactMap { Int($0) }
            if p.count == 4, p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1])) { list.append((name, ip)) }
        }
        return list.sorted { $0.0 < $1.0 }.prefix(4).map(\.1)
    }
}

/// One connection, one request, one answer.
@MainActor
private final class Call {
    let from: String
    private let c: NWConnection
    private weak var server: SyncServer?
    private var buffer = Data()
    private var need: Int?
    private var timer: DispatchWorkItem?
    private var over = false, answered = false

    var rid = "", since = "", name = "", phone = "", cursor = ""
    var records: [Record] = []
    var again = false

    init(_ c: NWConnection, _ from: String, _ server: SyncServer) { self.c = c; self.from = from; self.server = server }

    func begin() {
        c.stateUpdateHandler = { [weak self] s in
            MainActor.assumeIsolated {
                switch s {
                case .failed, .cancelled: self?.end()
                default: break
                }
            }
        }
        c.start(queue: .main)
        after(server?.limits.readSeconds ?? 10) { $0.end() }
        read()
    }

    private func after(_ s: Double, _ act: @escaping @MainActor (Call) -> Void) {
        timer?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if let self { act(self) } } }
        timer = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }

    private func read() {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            MainActor.assumeIsolated {
                guard let self, !self.over else { return }
                if let data, !self.answered, !self.waiting { self.buffer.append(data); if self.need == nil { guard self.head() else { return self.refuse() } } }
                if self.answered || self.waiting {
                    // The other side hung up. After an answer that means it was read.
                    if complete || error != nil { if self.answered, error == nil { self.server?.delivered(self) }; return self.end() }
                    return self.read()
                }
                if let n = self.need, self.buffer.count >= n {
                    let body = self.buffer.prefix(n)
                    self.buffer = Data()
                    self.timer?.cancel()
                    guard self.server?.handle(body, self) == true else { return self.refuse() }
                    return self.read()
                }
                if complete || error != nil { return self.end() }
                self.read()
            }
        }
    }
    private var waiting = false

    /// Checks the request line and headers. False means refuse. Sets `need` once the head is complete.
    private func head() -> Bool {
        guard let server else { return false }
        guard let cut = buffer.range(of: Data("\r\n\r\n".utf8)) else { return buffer.count <= server.limits.head }
        guard cut.lowerBound - buffer.startIndex <= server.limits.head else { return false }
        let lines = String(decoding: buffer[..<cut.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard first.count == 3, first[0] == "POST", first[2].hasPrefix("HTTP/1."), server.opens(first[1]) else { return false }
        var length: Int?
        for l in lines.dropFirst() {
            guard let colon = l.firstIndex(of: ":") else { return false }
            let value = l[l.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch l[..<colon].lowercased() {
            case "content-length":
                guard length == nil, value.utf8.count <= 8, value.utf8.allSatisfy({ (48...57).contains($0) }), let n = Int(value) else { return false }
                length = n
            case "transfer-encoding": return false
            default: break
            }
        }
        guard let length, length > 0, length <= server.limits.body else { return false }
        buffer = Data(buffer[cut.upperBound...])
        need = length
        return true
    }

    func hold(_ seconds: Double) {
        waiting = true
        after(seconds) { $0.answer() }
    }

    func answer() {
        guard !over, !answered else { return }
        timer?.cancel()
        waiting = false
        guard let server, let body = server.reply(self) else { return end() }
        records = []
        send("200 OK", body)
    }

    private func refuse() {
        guard !over, !answered else { return }
        server?.refused(from)
        send("404 Not Found", Data())
    }

    private func send(_ status: String, _ body: Data) {
        answered = true
        buffer = Data()
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/plain\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        let ok = status.hasPrefix("200")
        c.send(content: Data(head.utf8) + body, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] e in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Give the other side a moment to read and hang up, then close.
                if e != nil || !ok { self.after(0.5) { $0.end() } } else { self.after(15) { $0.end() } }
            }
        })
        if !ok { read() }
    }

    func end() {
        guard !over else { return }
        over = true
        timer?.cancel()
        c.cancel()
        server?.ended(self)
    }
}
