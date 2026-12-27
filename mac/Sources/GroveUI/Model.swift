import AppKit
import Combine
import GroveCore
import SwiftUI

enum Route: Hashable {
    case today, more, search, upcoming, all, done, reorder, lists, settings, voice, pair
    case list(String), details(String), focus(String)
}

/// Where a page is shown. Only one of the two has pages open at a time.
enum Stage { case panel, widget }
/// The three parts of the open widget.
enum Tab: String, CaseIterable { case tasks = "Tasks", calendar = "Calendar", mine = "Mine" }

struct Settings: Equatable {
    static let voices = [("en-IN", "English (India), mixed"), ("hi-IN", "Hindi"), ("en-US", "English (US)"), ("en-GB", "English (UK)")]
    enum Mode: String, CaseIterable { case system, light, dark }
    var mode = Mode.system
    var textScale = 1.0
    var widgetShown = true
    var widgetLarge = false
    var alerts: Bool?            // nil = follow the pairing: on here only while no phone is paired
    var quiet = false
    var quietFrom = 22 * 60
    var quietTo = 7 * 60
    var voice = Settings.systemVoice
    /// The speech language that fits this Mac's language and region, until the user picks one.
    static var systemVoice: String {
        if Locale.current.language.languageCode?.identifier == "hi" { return "hi-IN" }
        switch Locale.current.region?.identifier {
        case "IN": return "en-IN"
        case "US": return "en-US"
        default: return "en-GB"
        }
    }
    var serverSpeechAllowed = false
    var hotKey = HotKey.standard

    init() {}
    init(_ j: JSON) {
        mode = j["mode"].string.flatMap(Mode.init) ?? mode
        textScale = min(1.4, max(1, j["textScale"].double ?? textScale))
        widgetShown = j["widgetShown"].bool ?? widgetShown
        widgetLarge = j["widgetLarge"].bool ?? widgetLarge
        alerts = j["alerts"].bool
        quiet = j["quiet"].bool ?? quiet
        quietFrom = j["quietFrom"].int ?? quietFrom
        quietTo = j["quietTo"].int ?? quietTo
        voice = j["voice"].string ?? voice
        serverSpeechAllowed = j["serverSpeechAllowed"].bool ?? serverSpeechAllowed
        if let c = j["keyCode"].int, let m = j["keyMods"].int, let code = UInt32(exactly: c), let mods = UInt32(exactly: m) {
            let saved = HotKey(code: code, mods: mods)
            // Before version 2 a default was saved like a choice.
            if (j["v"].int ?? 1) >= 2 || !HotKey.retired.contains(saved) { hotKey = saved }
        }
    }
    var json: JSON {
        ["v": 2, "mode": .string(mode.rawValue), "textScale": .number(textScale), "widgetShown": .bool(widgetShown), "widgetLarge": .bool(widgetLarge),
         "alerts": alerts.map(JSON.bool) ?? .null, "quiet": .bool(quiet), "quietFrom": .of(quietFrom), "quietTo": .of(quietTo),
         "voice": .string(voice), "serverSpeechAllowed": .bool(serverSpeechAllowed),
         "keyCode": .of(Int(hotKey.code)), "keyMods": .of(Int(hotKey.mods))]
    }
}

/// The running task. Kept on this Mac only.
struct Focus: Equatable {
    var id: String
    var minutes: Int
    /// Seconds used before the last pause.
    var used: Double
    /// nil while paused.
    var since: Date?
    func elapsed(_ now: Date) -> Double { used + (since.map { max(0, now.timeIntervalSince($0)) } ?? 0) }
    func left(_ now: Date) -> Double { Double(minutes) * 60 - elapsed(now) }

    var json: JSON { ["id": .string(id), "minutes": .of(minutes), "used": .number(used), "since": .of(since.map(Instant.text))] }
    init(id: String, minutes: Int, used: Double = 0, since: Date?) { self.id = id; self.minutes = minutes; self.used = used; self.since = since }
    init?(_ j: JSON) {
        guard let id = j["id"].string else { return nil }
        self.init(id: id, minutes: j["minutes"].int ?? 25, used: j["used"].double ?? 0, since: Instant.date(j["since"].string))
    }
}

@MainActor
public final class AppModel: ObservableObject {
    public let store: Store
    public let server: SyncServer
    let keys: KeyStore
    let alerts: AlertCenter

    @Published private(set) var agenda = Agenda()
    /// The Deadlines list: every open task, in the order of the widget.
    @Published private(set) var rows: [Item] = []
    @Published private(set) var history: [Deadlines.Done] = []
    @Published private(set) var items: [Item] = []
    @Published private(set) var lists: [TaskList] = []
    @Published private(set) var stepCounts: [String: (done: Int, all: Int)] = [:]
    @Published private(set) var now: Stamp
    @Published private(set) var sync = SyncState()
    /// The key in the QR code on screen, until a phone has used it.
    @Published private(set) var offered: Data?
    @Published var path: [Route] = [] {
        didSet {
            if path.last != oldValue.last { settle() }
            // However its page is left, the microphone goes with it. Only tasks waiting for a yes stay.
            if let v = voice, v.stage != .review, !path.contains(.voice) { v.stop(); voice = nil }
        }
    }
    @Published private(set) var stage = Stage.panel
    // The widget.
    @Published var expanded = false
    @Published var adding = false { didSet { if adding, !oldValue { compose.suggested = suggestion } } }
    @Published var tab = Tab.tasks { didSet { if tab != oldValue { compose.suggested = suggestion } } }
    @Published var filter = Deadlines.Filter.all { didSet { if filter != oldValue { compose.suggested = suggestion } } }
    @Published var completed = false
    /// The chosen day in the calendar, and in the heatmap.
    @Published var day: Day { didSet { compose.suggested = suggestion } }
    @Published var heatDay: Day
    @Published var pick: String?
    @Published var compose = Capture()
    /// Bumped to ask the widget's add field to take the keyboard.
    @Published var focusAdd = 0
    /// Glass is replaced by a solid surface (Reduce Transparency or Increase Contrast).
    @Published var solid = false
    @Published private(set) var alertsBlocked = false
    /// There was a pairing, but its key cannot be read any more.
    @Published private(set) var keyLost = false
    @Published var selection: String?
    @Published var undo: UndoOffer?
    @Published var message: String?
    @Published var focus: Focus? { didSet { store.setMeta("focus", focus?.json.text) } }
    @Published var settings: Settings { didSet { if settings != oldValue { store.setMeta("settings", settings.json.text); settingsChanged(oldValue) } } }
    @Published var welcomed: Bool { didSet { store.setMeta("welcomed", welcomed ? "1" : nil) } }
    @Published var capture = Capture()
    @Published var overdueOpen = true
    /// Bumped to ask the capture field to take the keyboard.
    @Published var focusCapture = 0
    @Published var voice: VoiceSession?
    /// An edit to a repeating task that waits for "Only this one" or "This and future".
    @Published var pendingEdit: (id: String, set: [String: JSON])?
    @Published var pendingDelete: String?
    var editScope: [String: Store.Scope] = [:]
    /// Text being typed on the current page. It lives here, not in the page, so no way of leaving can lose it.
    struct Typing: Equatable { var id: String, field: String, text: String }
    private var typing: [Typing] = []

    var onSettings: (Settings, Settings) -> Void = { _, _ in }
    var closePanel: () -> Void = {}
    public var openPanel: () -> Void = {}
    /// Opens the widget to its full size where it is.
    var showWidget: () -> Void = {}
    /// Brings the open widget in front of everything.
    var raiseWidget: () -> Void = {}
    var collapseWidget: () -> Void = {}
    /// Lets another window (System Settings) come in front without closing the page.
    var stepAside: () -> Void = {}
    /// Fixed clock for captures and tests.
    var clock: () -> Date

    struct UndoOffer: Equatable {
        var text: String
        var changes: [Store.Change]
        /// A repeating task was changed once; the same change can still reach the later ones.
        var future: (id: String, set: [String: JSON])?
        var id = UUID()
        static func == (a: UndoOffer, b: UndoOffer) -> Bool { a.id == b.id }
    }

    let words: Words
    /// Where `history` put each finished task on a day.
    private var zone = TimeZone.current
    private var minute: Timer?
    private var undoTimer: Task<Void, Never>?
    private var bag: Set<AnyCancellable> = []

    public init(folder: URL, clock: @escaping () -> Date = Date.init, live: Bool = true) throws {
        store = try Store(folder: folder)
        server = SyncServer(store: store)
        server.onNetwork = live
        keys = KeyStore(folder: folder, store: store)
        self.clock = clock
        now = Stamp(clock())
        day = Stamp(clock()).day
        heatDay = Stamp(clock()).day
        let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "h a"
        words = Words(h24: !format.contains("a"))
        let db = store
        func meta(_ k: String) -> JSON { db.meta(k).flatMap { try? JSON.parse(Data($0.utf8)) } ?? .null }
        settings = Settings(meta("settings"))
        focus = Focus(meta("focus"))
        welcomed = store.meta("welcomed") == "1"
        alerts = AlertCenter(live: live)
        message = store.notice
        alerts.onPermission = { [weak self] in self?.alertsBlocked = $0 == .off }
        store.onChange = { [weak self] in self?.refresh() }
        store.onNews = { [weak self] in self?.server.news() }
        server.onStatus = { [weak self] in self?.serverChanged() }
        refresh()
        scheduleMinute()
    }

    public static var defaultFolder: URL {
        if let p = ProcessInfo.processInfo.environment["GROVE_HOME"], !p.isEmpty { return URL(fileURLWithPath: p, isDirectory: true) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Grove", isDirectory: true)
    }

    // MARK: Keeping the screen right

    func refresh() {
        let before = now
        now = Stamp(clock())
        // A chosen day that was simply "today" moves on at midnight.
        if before.day != now.day { if day == before.day { day = now.day }; if heatDay == before.day { heatDay = now.day } }
        store.backUp(now.day)
        let all = store.items
        if all != items || rows.isEmpty || before.day != now.day || zone != .current {
            zone = .current
            items = all
            rows = Deadlines.list(items, now: now)
            history = Deadlines.completed(items)
        }
        lists = store.lists
        var counts: [String: (Int, Int)] = [:]
        for s in store.records.values.compactMap(Step.init) {
            let c = counts[s.task] ?? (0, 0)
            counts[s.task] = (c.0 + (s.done ? 1 : 0), c.1 + 1)
        }
        stepCounts = counts.mapValues { (done: $0.0, all: $0.1) }
        agenda = Agenda.today(items, now: now)
        if let f = focus, store.item(f.id)?.open != true { focus = nil }
        updateSync()
        if let s = selection, !agenda.order.contains(s) { selection = nil }
        if let p = pick, !rows.contains(where: { $0.id == p }) { pick = nil }
        if let p = store.problem { message = p }
        rescheduleAlerts()
    }

    /// Fires once a minute, on the minute, so times, "Next" and overdue stay right without polling.
    private func scheduleMinute() {
        minute?.invalidate()
        let next = 60 - clock().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
        let t = Timer(timeInterval: next + 0.05, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
                self?.scheduleMinute()
            }
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        minute = t
    }

    /// After sleep or a clock change.
    func wake() { NSTimeZone.resetSystemTimeZone(); refresh(); scheduleMinute(); server.refresh() }

    var alertsOn: Bool { settings.alerts ?? !sync.paired }
    private func rescheduleAlerts() {
        let quiet = settings.quiet ? Quiet(from: settings.quietFrom, to: settings.quietTo) : nil
        alerts.replace(alertsOn ? Alerts.plan(items, now: clock(), words: words, quiet: quiet) : [])
    }

    private func settingsChanged(_ old: Settings) {
        refresh()
        onSettings(old, settings)
    }

    // MARK: Moving around

    var route: Route { path.last ?? .today }
    func go(_ r: Route) { if r == .today { path = [] } else if route != r { path.append(r) } }
    func back() { if !path.isEmpty { path.removeLast() } }
    /// Moves pages to the panel or the widget. Spoken tasks under review move along.
    func take(_ s: Stage) {
        guard stage != s else { return }
        if voice == nil { path = [] }
        stage = s
    }
    func present() { stage == .widget ? showWidget() : openPanel() }
    func openInWidget(_ r: Route) { take(.widget); path = [r]; showWidget() }
    /// Where the back button leads.
    var parentTitle: String { path.count > 1 ? path[path.count - 2].title(self) : stage == .widget ? tab.rawValue : "Today" }

    func item(_ id: String) -> Item? { items.first { $0.id == id } }
    func listName(_ id: String?) -> String? { id.flatMap { i in lists.first { $0.id == i }?.name } }

    // MARK: Actions

    func offer(_ text: String, _ changes: [Store.Change], future: (id: String, set: [String: JSON])? = nil) {
        guard !changes.isEmpty else { return }
        undo = UndoOffer(text: text, changes: changes, future: future)
        undoTimer?.cancel()
        // This one is also a question, so it waits until the panel has shown it.
        if future == nil || panelOpen || stage == .widget { startUndoTimer() }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text + ". Undo is available.", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    var panelOpen = false { didSet { if panelOpen, !oldValue { alerts.check(); if undo?.future != nil { startUndoTimer() } } } }

    private func startUndoTimer() {
        guard let o = undo else { return }
        undoTimer?.cancel()
        undoTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(o.future == nil ? 6 : 12))
            if !Task.isCancelled, self?.undo == o { self?.undo = nil }
        }
    }

    /// "Apply to future ones too". One Undo still takes back all of it.
    func applyToFuture() {
        guard let u = undo, let f = u.future else { return }
        offer("Applied to future ones", store.change(f.id, f.set, .future) + u.changes)
    }

    func undoLast() {
        guard let u = undo else { return }
        undo = nil
        store.write(u.changes)
    }

    func toggle(_ id: String) {
        settle(id)
        guard let i = store.item(id) else { return }
        if i.done == nil {
            if focus?.id == id { focus = nil }
            offer("Done", store.complete(id, now: clock()))
        } else { offer("Back on the list", store.reopen(id)) }
    }

    func moveOverdue() { offer("Moved to today", store.moveToToday(agenda.overdue.map(\.id), now: clock())) }
    func moveToToday(_ id: String) { offer("Moved to today", store.moveToToday([id], now: clock())) }

    func delete(_ id: String, _ scope: Store.Scope? = nil) {
        guard let i = store.item(id) else { return }
        if i.rule != nil, scope == nil { pendingDelete = id; return }
        pendingDelete = nil
        if pendingEdit?.id == id { pendingEdit = nil }
        typing.removeAll { $0.id == id }
        path.removeAll { $0 == .details(id) || $0 == .focus(id) }
        offer("Deleted", store.delete(id, scope ?? .future, now: clock()))
    }

    /// Saves an edit at once. A repeating task first asks how far the change reaches, once per visit.
    func edit(_ id: String, _ set: [String: JSON]) {
        guard let i = store.item(id) else { return }
        if set.keys.allSatisfy(Store.untemplated.contains) { store.change(id, set); return }
        if i.rule != nil, editScope[id] == nil {
            var s = pendingEdit?.id == id ? pendingEdit!.set : [:]
            s.merge(set) { $1 }
            pendingEdit = (id, s)
            return
        }
        store.change(id, set, editScope[id] ?? .future)
    }

    func resolveEdit(_ scope: Store.Scope) {
        guard let p = pendingEdit else { return }
        pendingEdit = nil
        editScope[p.id] = scope
        store.change(p.id, p.set, scope)
    }

    /// A change made from a menu, where there is no page to ask on.
    func quickEdit(_ id: String, _ set: [String: JSON], _ text: String) {
        guard let i = store.item(id) else { return }
        if i.rule == nil || set.keys.allSatisfy(Store.untemplated.contains) { offer(text, store.change(id, set)) } else { offer(text + " for this one", store.change(id, set, .one), future: later(id, set)) }
    }
    /// The same change for the later ones, if they would still have a day. Without one the series would end without a word.
    private func later(_ id: String, _ set: [String: JSON]) -> (id: String, set: [String: JSON])? {
        guard let r = store.records[id] else { return nil }
        let kept = r["template"].object
        return ["start", "deadline"].allSatisfy { (set[$0] ?? kept?[$0] ?? r[$0]).isNull } ? nil : (id, set)
    }

    /// Called on every keystroke.
    func type(_ id: String, _ field: String, _ text: String) {
        typing.removeAll { $0.id == id && $0.field == field }
        typing.append(Typing(id: id, field: field, text: text))
    }

    /// Saves what is being typed.
    func saveTyping() {
        let all = typing
        typing = []
        for t in all {
            let text = t.field == "notes" ? t.text : t.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.field == "step" { if !text.isEmpty { _ = store.addStep(t.id, text) }; continue }
            guard let r = store.records[t.id], (r[t.field].string ?? "") != text, t.field == "notes" || !text.isEmpty else { continue }
            if r.type == "list" { offer("List renamed", store.write([.init(t.id, "list", [t.field: .string(text)])])) } else { edit(t.id, [t.field: .string(text)]) }
        }
    }

    /// The page is being left, or its task finished: nothing typed or changed there may be lost.
    /// An unanswered "how far does this reach" is saved for this one only, which is the smaller step.
    func settle(_ only: String? = nil) {
        saveTyping()
        pendingDelete = nil
        if let p = pendingEdit, only == nil || p.id == only {
            pendingEdit = nil
            offer("Saved for this one", store.change(p.id, p.set, .one), future: later(p.id, p.set))
        }
        if only == nil { editScope = [:] }
    }

    func start(_ id: String) {
        if focus?.id != id { focus = Focus(id: id, minutes: store.item(id)?.duration ?? 25, since: clock()) }
        go(.focus(id))
    }

    func addCapture() {
        guard let d = capture.draft(at: clock()) else { return }
        let r = store.add([d], now: clock())
        guard !r.undo.isEmpty else { return }
        capture = Capture()
        let today = (d.start ?? d.deadline)?.day
        offer(today == now.day ? "Added to today" : today.map { "Added for \(Words.day($0, today: now.day))" } ?? "Added, no date", r.undo)
    }

    /// The widget's add field. It stays open for the next one.
    func addCompose() {
        guard let d = compose.draft(at: clock()) else { return }
        let r = store.add([d], now: clock())
        guard !r.undo.isEmpty else { return }
        compose = Capture()
        compose.suggested = suggestion
        let due = (d.deadline ?? d.start)?.day
        // The new task must be in view.
        if !expanded || tab == .tasks {
            completed = false
            if let id = r.ids.first, let i = store.item(id), !Deadlines.shows(filter, i, now) { filter = .all }
        } else if tab == .calendar, let due { day = due }
        offer(due.map { "Added for \(inside(Words.day($0, today: now.day)))" } ?? "Added, no date", r.undo)
    }
    /// The day a new task gets when nothing else is said: the one being looked at.
    private var suggestion: Day? {
        if expanded, tab == .calendar { return day }
        if expanded, tab == .mine || completed { return nil }
        return [.today: now.day, .tomorrow: now.day + 1, .week: now.day + 7][filter]
    }

    /// Drag and drop in the Deadlines list. `visible` are the rows on screen.
    func move(_ id: String, to n: Int, visible: [String]) {
        guard visible.indices.contains(n) else { return }
        offer("Moved", store.place(Deadlines.move(rows, visible: visible, id: id, to: n)))
    }
    func paint(_ id: String, _ c: Tint?) { quickEdit(id, ["color": .of(c?.rawValue)], c == nil ? "Colour removed" : "Marked \(c!.rawValue)") }
    /// Moves the due day and keeps the time.
    func setDue(_ id: String, _ d: Day?) {
        guard let i = store.item(id) else { return }
        guard let d else { return quickEdit(id, ["deadline": nil, "start": nil], "Date removed") }
        let name = i.deadline == nil && i.start != nil ? "start" : "deadline"
        quickEdit(id, [name: .string(Stamp(day: d, minute: Deadlines.due(i)?.minute).description)], "Moved to \(inside(Words.day(d, today: now.day)))")
    }

    func typeInstead() {
        if stage == .widget { adding = true; focusAdd += 1 } else { focusCapture += 1 }
    }

    func add(_ drafts: [Draft]) -> Bool {
        let r = store.add(drafts, now: clock())
        offer("Added \(drafts.count) task\(drafts.count == 1 ? "" : "s")", r.undo)
        return !r.undo.isEmpty
    }

    // MARK: Voice

    /// Opens the voice page. Tasks still under review stay there. `listen` false: the page waits for a click before the microphone starts.
    func beginVoice(listen: Bool = true) {
        if let v = voice {
            path = [.voice]
            present()
            if listen, v.stage == .ready { v.begin() }
            return
        }
        let v = VoiceSession(settings: settings, source: makeSpeech(settings.voice), clock: clock)
        voice = v
        path = [.voice]
        present()
        if listen { v.begin() } else { v.stage = .ready }
    }
    var makeSpeech: (String) -> SpeechSource = { AppleSpeech(locale: $0) }

    func endVoice() {
        voice?.stop()
        voice = nil
        path.removeAll { $0 == .voice }
    }

    // MARK: Pairing and sync

    /// Starts listening if this Mac is paired. Called once, at launch.
    public func startSync() {
        // Off the main thread: after an update macOS may first ask the person whether Grove may read its own key.
        let keys = keys
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = Result { try keys.load() }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.haveKey(found) } }
        }
    }
    func haveKey(_ found: Result<Data?, Error>) {
        switch found {
        case .success(let k): keyLost = false; if let k, server.secret == nil { server.start(k) }
        case .failure: keyLost = true
        }
        updateSync()
    }

    /// The code on the pairing page. A new key is kept only once a phone has used it.
    func showPairing() {
        if server.secret == nil { server.forgetPhones(); offered = Vault.newSecret(); server.start(offered!) }
        updateSync()
    }
    func hidePairing() {
        guard offered != nil else { return }
        offered = nil
        server.stop()
        updateSync()
    }
    /// Replaced in captures, so no picture shows a real address or name.
    var whereabouts: () -> (hosts: [String], name: String) = { (SyncServer.addresses(), Foundation.Host.current().localizedName ?? "Mac") }
    var pairLink: String? {
        guard let k = server.secret, let port = sync.port else { return nil }
        return Vault(secret: k).pairLink(hosts: whereabouts().hosts, port: port, name: whereabouts().name)
    }

    private func serverChanged() {
        if let k = offered, !server.phones.isEmpty {
            do { try keys.save(k); offered = nil; keyLost = false } catch { message = "Grove could not save the pairing in the Keychain. It works until you quit Grove, then you must pair again."; offered = nil }
        }
        updateSync()
    }

    /// Cuts off every phone. Tasks stay on both sides.
    func unpair() {
        server.stop()
        keyLost = false
        server.forgetPhones()
        keys.delete()
        offered = nil
        updateSync()
    }

    func eraseEverything() {
        unpair()
        focus = nil
        undo = nil
        store.eraseAll()
        path = []
    }

    private func updateSync() {
        var s = SyncState()
        s.paired = server.secret != nil && offered == nil
        s.keyLost = keyLost
        s.phones = server.phones.map { SyncState.Phone(id: $0.key, name: $0.value.name, waiting: store.waiting(after: $0.value.since), seen: $0.value.seen) }.sorted { $0.name < $1.name }
        if case .failed(let why) = server.reach { s.problem = why }
        if case .listening(let port) = server.reach { s.port = port }
        s.now = clock()
        if s != sync { sync = s }
    }

    // MARK: Links

    public func open(url: URL) {
        take(.widget)
        switch url.host {
        case "pair": message = "Open this code with Grove on your phone."
        case "voice": beginVoice(listen: false) // any web page can open a link, so it never starts the microphone
        default: break
        }
        raiseWidget()
    }
}

/// What this Mac honestly knows about its phones.
struct SyncState: Equatable {
    struct Phone: Equatable, Identifiable { var id: String, name: String, waiting: Int, seen: Date }
    var paired = false
    var keyLost = false
    var phones: [Phone] = []
    var problem: String?
    var port: Int?
    var now = Date()

    static func == (a: SyncState, b: SyncState) -> Bool {
        a.paired == b.paired && a.keyLost == b.keyLost && a.port == b.port && a.problem == b.problem && a.phones.map(\.waiting) == b.phones.map(\.waiting) && a.phones.map(\.name) == b.phones.map(\.name)
            && a.phones.map { a.ago($0.seen) } == b.phones.map { b.ago($0.seen) }
    }

    func ago(_ d: Date) -> String {
        let m = Int(now.timeIntervalSince(d) / 60)
        return m < 1 ? "just now" : m < 60 ? "\(m) min ago" : m < 1440 ? "\(m / 60) h ago" : m < 2880 ? "yesterday" : "\(m / 1440) days ago"
    }
    func text(_ p: Phone) -> String {
        p.waiting == 0 ? "Up to date, \(ago(p.seen))" : "\(p.waiting) change\(p.waiting == 1 ? "" : "s") waiting. \(p.waiting == 1 ? "It" : "They") will sync when your phone is on this Wi-Fi"
    }
    var waiting: Int { phones.map(\.waiting).max() ?? 0 }
    var text: String {
        if !paired, keyLost { return "Grove can no longer read its pairing key. This can happen after an update. Your tasks are safe. Pair your phone again to sync." }
        if !paired { return "Only on this Mac" }
        if let problem { return problem }
        guard let p = phones.max(by: { ($0.waiting, $1.seen) < ($1.waiting, $0.seen) }) else { return "Waiting for your phone" }
        return text(p)
    }
    /// One small word for the widget, only when a phone is behind and has not called for a while.
    var word: String? {
        guard paired else { return keyLost ? "Sync off" : nil }
        if problem != nil { return "Sync off" }
        return phones.contains { $0.waiting > 0 && now.timeIntervalSince($0.seen) > 600 } ? "Waiting to sync" : nil
    }
}
