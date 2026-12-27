import AppKit
import GroveCore
@testable import GroveUI

/// Drives the real panel code without showing it: keys, undo, capture, voice review, repeats, pairing state.
@MainActor func uiChecks() async -> Int32 {
    var passed = 0, failed = 0
    func check(_ ok: Bool, _ why: String) { if ok { passed += 1 } else { failed += 1; print("FAIL", why) } }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("grove-ui-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    guard let m = try? seeded(dir) else { print("FAIL seed"); return 1 }
    let c = PanelController(model: m, item: nil)
    func key(_ code: UInt16, _ chars: String = "", _ mods: NSEvent.ModifierFlags = []) -> Bool {
        c.handle(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!)
    }
    let order = m.agenda.order
    check(order.count == 6, "today has six rows, got \(order.count)")
    _ = key(125)
    check(m.selection == order[0], "down selects the first")
    _ = key(125)
    check(m.selection == order[1], "down again selects the second")
    _ = key(126)
    check(m.selection == order[0], "up goes back")
    _ = key(49)
    check(m.item(order[0])?.done != nil && m.undo != nil, "space ticks and offers undo")
    check(m.selection == order[1], "the selection moves on")
    _ = key(6, "z", .command)
    check(m.item(order[0])?.done == nil && m.undo == nil, "command Z brings it back")
    m.selection = order[1]
    _ = key(36)
    check(m.route == .details(order[1]), "return opens it")
    _ = key(53)
    check(m.route == .today, "escape goes back")
    check(!key(0, "a"), "letters go to the field")
    _ = key(3, "f", .command)
    check(m.route == .search, "command F searches")
    m.path = []

    // Capture and chips.
    m.capture.text = "Dentist friday 4pm for 30 min #home !"
    let d = m.capture.draft(at: m.clock())
    check(d?.title == "Dentist" && d?.duration == 30 && d?.high == true && d?.start == Stamp("2027-01-01T16:00"), "the line is understood: \(String(describing: d))")
    let span = m.capture.parsed(at: m.clock()).spans.first { $0.kind == .duration }!
    m.capture.dropped.insert(span.text)
    check(m.capture.draft(at: m.clock())?.title == "Dentist for 30 min", "a removed chip puts its words back")
    let n = m.items.count
    m.addCapture()
    check(m.items.count == n + 1 && m.capture.text.isEmpty && m.lists.count == 2, "return adds one task and reuses the list")
    m.undoLast()
    check(m.items.count == n, "undo takes it away")

    // Voice: nothing is saved until Add, and all at once.
    m.makeSpeech = { _ in ScriptedSpeech("pay electricity bill tomorrow by 5 pm and call mum at 7 pm and buy milk") }
    m.beginVoice()
    m.voice!.finish(at: m.clock())
    check(m.voice!.lines.count == 3 && m.items.count == n, "three tasks to review, none saved")
    check(m.voice!.lines[0].draft.title == "Pay electricity bill" && m.voice!.lines[0].draft.deadline == Stamp("2026-12-29T17:00"), "the first is right")
    _ = m.add(m.voice!.lines.map(\.draft))
    m.endVoice()
    check(m.items.count == n + 3, "all three saved")
    m.undoLast()
    check(m.items.count == n, "one undo removes all three")

    // Repeats ask how far a change reaches.
    m.capture.text = "Gym every day 7am"
    m.addCapture()
    let gym = m.items.first { $0.title == "Gym" }!
    m.edit(gym.id, ["title": "Swim"])
    check(m.pendingEdit != nil && m.item(gym.id)?.title == "Gym", "a repeating task asks first")
    m.resolveEdit(.one)
    m.toggle(gym.id)
    let next = m.items.first { $0.open && $0.rule != nil }
    check(m.item(gym.id)?.title == "Swim" && next?.title == "Gym", "only this one: the next keeps the old title")
    m.delete(next!.id)
    check(m.pendingDelete == next!.id, "deleting a repeat asks too")
    m.delete(next!.id, .future)
    check(!m.items.contains { $0.open && $0.rule != nil }, "this and future: the series ends")

    // Sync wording.
    var s = SyncState()
    check(s.text == "Only on this Mac", "not paired")
    s.paired = true
    s.phones = [.init(id: "a", name: "Phone", waiting: 0, seen: s.now.addingTimeInterval(-130))]
    check(s.text == "Up to date, 2 min ago", s.text)
    s.phones[0].waiting = 3
    check(s.text == "3 changes waiting. They will sync when your phone is on this Wi-Fi", s.text)
    s.phones[0].waiting = 1
    check(s.text == "1 change waiting. It will sync when your phone is on this Wi-Fi", s.text)
    m.showPairing()
    check(m.offered != nil && !m.sync.paired, "a code on screen is not yet a pairing")
    m.hidePairing()
    check(m.server.secret == nil && !FileManager.default.fileExists(atPath: dir.appendingPathComponent("test-key").path), "leaving the page forgets the code")
    m.eraseEverything()
    check(m.items.isEmpty, "erase leaves nothing")
    leavingChecks(check)
    await widgetChecks(check)
    await reviewChecks(check)
    print("interface \(passed) passed" + (failed > 0 ? ", \(failed) FAILED" : ""))
    return failed == 0 ? 0 : 1
}

/// Leaving a page must never lose what was typed or changed there, and nothing starts or stops behind a person's back.
@MainActor func leavingChecks(_ check: (Bool, String) -> Void) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("grove-ui-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    guard let m = try? seeded(dir) else { return check(false, "seed") }
    m.capture.text = "Gym every day 7am"
    m.addCapture()
    let gym = m.items.first { $0.title == "Gym" }!.id
    m.path = [.details(gym)]
    m.edit(gym, ["title": "Swim"])
    check(m.item(gym)?.title == "Gym", "it asks first")
    m.back()
    check(m.item(gym)?.title == "Swim", "going back keeps an edit to a repeating task")
    check(m.undo?.text == "Saved for this one" && m.undo?.future != nil, "and offers the later ones")
    m.applyToFuture()
    check(m.store.records[gym]?["template"]["title"] == "Swim", "apply to future ones too")
    m.undoLast()
    check(m.item(gym)?.title == "Gym" && m.store.records[gym]?["template"]["title"] != "Swim", "one undo takes back both")
    m.path = [.details(gym)]
    m.edit(gym, ["title": "Row"])
    check(m.pendingEdit != nil, "the next visit asks again")
    m.path = []
    check(m.item(gym)?.title == "Row", "closing the page keeps it too")
    m.path = [.details(gym)]
    m.edit(gym, ["repeat": nil])
    m.path = []
    m.applyToFuture()
    m.toggle(gym)
    check(!m.items.contains { $0.open && $0.title == "Row" }, "stopping a repeat for future ones stops it")
    m.undoLast()

    // Typing without pressing Return.
    let walk = m.items.first { $0.title == "Evening walk" }!.id
    m.path = [.details(walk)]
    m.type(walk, "title", "Evening wal")
    m.type(walk, "title", "Evening stroll ")
    m.type(walk, "notes", "By the lake")
    m.type(walk, "step", "Take water")
    m.path = []
    check(m.item(walk)?.title == "Evening stroll" && m.item(walk)?.notes == "By the lake" && m.store.steps(walk).count == 1, "typed text is saved without Return")
    m.path = [.details(walk)]
    m.type(walk, "title", "  ")
    m.path = []
    check(m.item(walk)?.title == "Evening stroll", "an emptied title is not saved")
    let home = m.lists.first { $0.name == "Home" }!.id
    m.path = [.lists, .list(home)]
    m.type(home, "name", "House")
    m.path = []
    check(m.listName(home) == "House", "a list name is saved without Return")
    m.undoLast()
    check(m.listName(home) == "Home", "and can be undone")

    // Priority from the right-click menu.
    m.capture.text = "Read every day 9pm"
    m.addCapture()
    let read = m.items.first { $0.title == "Read" }!.id
    m.quickEdit(read, ["prio": 1], "High priority")
    check(m.item(read)?.high == true && m.pendingEdit == nil && m.undo?.future != nil, "priority on a repeating task changes at once")
    m.quickEdit(walk, ["prio": 1], "High priority")
    check(m.item(walk)?.high == true && m.undo?.future == nil, "and on an ordinary one")

    // Voice.
    var starts = 0
    final class Counting: SpeechSource {
        var onDevice = true, available = true
        let begun: () -> Void
        init(_ b: @escaping () -> Void) { begun = b }
        func start(words: @escaping (String) -> Void, failed: @escaping (Trouble) -> Void) { begun(); words("buy milk") }
        func stop() {}
    }
    m.makeSpeech = { _ in Counting { starts += 1 } }
    m.open(url: URL(string: "grove://voice")!)
    check(m.route == .voice && m.voice?.stage == .ready && starts == 0, "a link opens the voice page but not the microphone")
    m.beginVoice()
    check(starts == 1, "a person starts it")
    m.voice!.finish(at: m.clock())
    m.path = []
    m.beginVoice()
    check(m.voice?.lines.count == 1 && m.voice?.stage == .review && m.route == .voice && starts == 1, "tasks under review survive leaving and coming back")
    m.open(url: URL(string: "grove://voice")!)
    check(m.voice?.lines.count == 1 && starts == 1, "also when a link is opened")
    m.endVoice()

    // Audio thread and main thread share one request.
    let shared = Shared<NSMutableData>()
    DispatchQueue.concurrentPerform(iterations: 20_000) { i in if i % 2 == 0 { shared.set(i % 4 == 0 ? NSMutableData() : nil) } else { shared.with { $0.append(Data([1])) } } }
    check(true, "no crash while the request is swapped under load")

    // Shortcuts.
    let taken: [[String: Any]] = [["kHISymbolicHotKeyCode": 49, "kHISymbolicHotKeyModifiers": 6144, "kHISymbolicHotKeyEnabled": 1], ["kHISymbolicHotKeyCode": 49, "kHISymbolicHotKeyModifiers": 2560, "kHISymbolicHotKeyEnabled": 0]]
    let inputSource = HotKey(code: 49, mods: 6144)
    check(inputSource.usedByMacOS(taken) && !HotKey.candidates.contains(inputSource), "control option space belongs to switching keyboards")
    check(!HotKey(code: 49, mods: 2560).usedByMacOS(taken) && !HotKey.standard.usedByMacOS(), "a switched-off macOS shortcut is free, and the default is free here")
    let spotlight = HotKey.systemKeys().first { ($0["kHISymbolicHotKeyEnabled"] as? NSNumber)?.boolValue == true }
    let one = HotKeyCenter(), two = HotKeyCenter()
    if let k = spotlight, let c = k["kHISymbolicHotKeyCode"] as? NSNumber, let mods = k["kHISymbolicHotKeyModifiers"] as? NSNumber { check(!one.set(HotKey(code: c.uint32Value, mods: mods.uint32Value & 6912), {}), "a macOS shortcut is reported as taken") }
    let odd = HotKey(code: 105, mods: 6912) // F13 with every modifier
    check(one.set(odd, {}) && !two.set(odd, {}), "a shortcut that is already registered is reported as taken")
    one.clear(); two.clear()

    // Notifications refused by the person.
    m.alerts.permission = .off
    check(m.alertsBlocked, "settings can say that macOS blocks the alerts")
    m.alerts.permission = .unknown

    // An unreadable pairing key.
    let tasks = m.items.count, file = dir.appendingPathComponent("test-key")
    try? Data([1, 2, 3]).write(to: file)
    m.haveKey(Result { try m.keys.load() })
    check(m.keyLost && m.sync.text.contains("tasks are safe") && m.sync.text.contains("Pair your phone again") && m.items.count == tasks, "a lost key is explained and costs no task")
    try? m.keys.save(Data(repeating: 7, count: 32))
    check((try? m.keys.load()) == Data(repeating: 7, count: 32), "pairing again replaces it")
    m.keys.delete()

    m.server.stop()
}
