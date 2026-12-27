import AppKit
import GroveCore
@testable import GroveUI

/// Drives the real widget window far outside every screen, with mouse and key events made here, so nothing of the person's is touched.
@MainActor func widgetChecks(_ check: @escaping (Bool, String) -> Void) async {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("grove-ui-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    guard let m = try? seeded(dir) else { return check(false, "seed") }
    m.welcomed = true
    m.refresh()
    let c = WidgetController(model: m), w = c.panel
    c.visible = false
    c.put(topLeft: NSPoint(x: -15000, y: -15000))
    w.orderFrontRegardless()
    func wait(_ ms: Int = 250) async { try? await Task.sleep(for: .milliseconds(ms)) }
    func click(_ x: CGFloat, _ y: CGFloat) async { mouse(w, .leftMouseDown, CGPoint(x: x, y: y)); await wait(30); mouse(w, .leftMouseUp, CGPoint(x: x, y: y)); await wait() }
    func key(_ code: UInt16, _ chars: String = "", _ mods: NSEvent.ModifierFlags = []) -> Bool {
        c.handle(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!)
    }
    await wait(600)

    // At rest.
    let ids = m.rows.map(\.id), title = { (id: String) in m.item(id)?.title ?? "?" }
    check(ids.count == 9 && !w.canBecomeKey, "at rest it lists every open task and never takes the keyboard")
    // Rows start under the title and the chips: 30 points each.
    let first: CGFloat = 11 + 28 + 4 + 26 + 4 + 15
    let place = w.pane
    mouse(w, .leftMouseDown, CGPoint(x: 150, y: first + 4 * 30))
    for k in 1...10 { mouse(w, .leftMouseDragged, CGPoint(x: 150, y: first + 4 * 30 - CGFloat(k) * 12)); await wait(16) }
    mouse(w, .leftMouseUp, CGPoint(x: 150, y: first))
    await wait()
    check(m.rows.map(\.id) == [ids[4]] + ids[..<4] + ids[5...], "the fifth row is dragged to the top: \(m.rows.map(\.title))")
    check(w.pane == place && m.path.isEmpty && !m.expanded, "the window stays, and a drag is not a click")
    let again = try? Store(folder: dir)
    check(again.map { Deadlines.list($0.items, now: m.now).map(\.id) } == m.rows.map(\.id), "the order is saved")
    let second = m.rows[1].id
    await click(26, first + 30)
    check(m.item(second)?.done != nil && m.undo != nil && !m.rows.contains { $0.id == second }, "the circle ticks: \(title(second))")
    m.undoLast()
    check(m.rows[1].id == second, "undo puts it back in its place")

    // Added elsewhere, seen here at once.
    m.capture.text = "Buy stamps"
    m.addCapture()
    check(m.rows.contains { $0.title == "Buy stamps" }, "a task without a date from the menu bar panel is in the widget")
    let phone = Record(untrusted: ["id": "from-phone", "type": "task", "f": ["title": ["v": "From the phone", "t": "1766800000001-0000-bbbbbbbb", "b": ""], "color": ["v": "green", "t": "1766800000001-0000-bbbbbbbb", "b": ""]]])!
    _ = m.store.answer(since: "", records: [phone])
    check(m.rows.first { $0.id == "from-phone" }?.color == .green, "and so is one from the phone, with its colour")

    // Opening, Details, going back.
    await click(150, first)
    check(m.expanded && m.path == [.details(m.rows[0].id)] && w.canBecomeKey, "a row opens its details in the same window")
    check(w.pane.width == 520 && w.pane.minX == place.minX && w.pane.maxY == place.maxY, "it grows from its own corner: \(w.pane)")
    m.edit(m.rows[0].id, ["color": "red"])
    check(m.rows[0].color == .red, "colour in Details")
    _ = key(53)
    check(m.path.isEmpty && m.expanded, "escape goes back to the list")
    _ = key(53)
    await wait()
    check(!m.expanded && w.pane.width == place.width && !w.canBecomeKey, "escape again makes it small")
    await click(60, 24)
    check(m.expanded && m.path.isEmpty, "the title opens it")

    // Keyboard in the list.
    m.adding = false
    await wait(100)
    let order = m.rows.map(\.id)
    _ = key(125); _ = key(125)
    check(m.pick == order[1], "arrows choose")
    _ = key(126, "", .option)
    check(m.rows.first?.id == order[1], "option and an arrow move it")
    m.pick = nil

    // Adding.
    m.filter = .tomorrow
    m.adding = true
    m.focusAdd += 1
    await wait()
    if let t = w.firstResponder as? NSTextView { t.insertText("Return the drill", replacementRange: t.selectedRange()) } else { check(false, "the add field has the keyboard, got \(String(describing: w.firstResponder))") }
    await wait(100)
    check(m.compose.text == "Return the drill", "typing reaches the field")
    m.compose.color = .orange
    w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
    await wait()
    let drill = m.items.first { $0.title == "Return the drill" }
    check(drill?.deadline == Stamp("2026-12-29") && drill?.color == .orange && m.compose.text.isEmpty && m.compose.color == nil, "return adds it, for the day being looked at: \(String(describing: drill?.deadline))")
    m.compose.text = "Call Asha friday 4pm"
    check(m.compose.draft(at: m.clock())?.start == Stamp("2027-01-01T16:00"), "a day in the words wins over the one being looked at")
    m.compose.chosen = Stamp("2026-12-30")
    check(m.compose.draft(at: m.clock())?.start == Stamp("2026-12-30T16:00"), "a day picked with a button wins over the words and keeps the time")
    m.addCompose()
    check(m.filter == .all && m.rows.contains { $0.title == "Call Asha" }, "a new task is never outside the filter")
    m.tab = .calendar
    m.day = Day("2027-01-09")!
    m.compose.text = "Pack bags"
    m.addCompose()
    check(m.items.first { $0.title == "Pack bags" }?.deadline == Stamp("2027-01-09"), "the calendar adds on the chosen day")

    // Menu actions, also on a repeating task.
    m.compose.text = "Gym every day 7pm"
    m.tab = .tasks
    m.addCompose()
    let gym = m.items.first { $0.title == "Gym" }!.id
    m.paint(gym, .blue)
    check(m.item(gym)?.color == .blue && m.undo?.future == nil && m.store.records[gym]!["template"].isNull, "colouring a repeating task asks nothing")
    m.setDue(gym, m.now.day + 1)
    check(m.item(gym)?.start == Stamp("2026-12-29T19:00") && m.undo?.future != nil, "a new day keeps the time")
    m.setDue(drill!.id, nil)
    check(m.item(drill!.id)?.deadline == nil, "no date")
    let done = m.history.count
    m.toggle(drill!.id)
    check(m.history.count == done + 1 && m.history.contains { $0.id == drill!.id }, "a finished task is in the history")

    // The heatmap is clicked, not guessed.
    m.tab = .mine
    m.adding = false
    await wait()
    let was = m.heatDay
    _ = key(123)
    check(m.heatDay == was - 7, "arrows move by week in the year")
    let left: CGFloat = 20 + 28, pitch = (520 - 40 - 28) / 53.0
    for y in stride(from: 190.0, to: 260, by: 2) where m.heatDay != Day("2026-03-04")! { await clickFast(w, left + 9.5 * pitch, y) } // week of 2 March
    check(m.heatDay == Day("2026-03-04")!, "a click in the year picks that day, got \(m.heatDay)")

    // The shortcut.
    m.expanded = false
    await wait()
    c.raise()
    check(c.raised && m.expanded && m.adding && m.tab == .tasks && w.level == .statusBar, "the shortcut brings it to the front, ready to type")
    m.compose.text = "half a tho"
    _ = key(53)
    check(c.raised && m.compose.text.isEmpty, "escape first clears what was typed")
    _ = key(53)
    check(!c.raised && !m.expanded && w.level.rawValue < 0, "then sends it back to the desktop, small as before")
    m.compose.text = "half a tho"
    c.raise()
    c.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
    await wait()
    if c.fixed { c.lower() }
    check(!c.raised && m.compose.text == "half a tho", "typed text waits for the next time")
    m.compose = Capture()
    m.settings.widgetShown = false
    c.show(false)
    c.raise()
    check(c.raised && m.expanded, "a hidden widget comes with the shortcut")
    c.show(false)
    check(m.expanded, "and stays while it is in front")
    c.lower()
    m.settings.widgetShown = true
    m.makeSpeech = { _ in ScriptedSpeech("buy milk tomorrow") }
    m.take(.widget)
    m.beginVoice()
    m.voice!.pause = 0.05
    m.voice!.listen()
    check(m.voice?.found.map(\.title) == ["buy milk"], "tasks show while speaking: \(String(describing: m.voice?.found.map(\.title)))")
    await wait()
    check(m.voice?.stage == .review && m.voice?.lines.count == 1 && m.expanded, "it finishes by itself after a pause, inside the widget")
    c.raise()
    c.lower()
    check(m.voice?.lines.count == 1, "tasks to review survive the shortcut")
    m.take(.panel)
    check(m.route == .voice && m.voice != nil, "and move to the panel")
    m.endVoice()
    m.makeSpeech = { _ in FailingSpeech(.dictation) }
    m.take(.widget)
    m.beginVoice()
    m.stepAside()
    check(m.voice?.stage == .failed(.dictation) && m.route == .voice && m.expanded, "Dictation off: the page waits while System Settings is open")
    for e in [("kAFAssistantErrorDomain", 1101), ("kAFAssistantErrorDomain", 201), ("kLSRErrorDomain", 201)] { check(Trouble.isDictation(NSError(domain: e.0, code: e.1)), "\(e) means Dictation") }
    check(!Trouble.isDictation(NSError(domain: "kAFAssistantErrorDomain", code: 1110)) && Trouble.dictation.settings != nil, "silence does not")
    m.endVoice()

    // Always whole on the screen.
    for area in [NSRect(x: 0, y: 70, width: 1280, height: 705), NSRect(x: -1920, y: 200, width: 1920, height: 1055), NSRect(x: 0, y: 0, width: 1024, height: 600)] {
        for scale in [1, 1.18] as [CGFloat] {
            let s = WidgetController.full(scale, in: area)
            for p in [NSPoint(x: area.maxX, y: area.minY), NSPoint(x: area.minX - 500, y: area.maxY + 500), NSPoint(x: area.midX, y: area.midY)] { check(area.contains(WidgetController.frame(s, topLeft: p, in: area)), "fits \(area) at \(scale)") }
        }
    }

    // Settings saved by earlier versions.
    let g = HotKey(code: 5, mods: 2048)
    check(HotKey.candidates[0] == g && g.label == "\u{2325}G" && !g.usedByMacOS(), "option G is the default: \(g.label)")
    check(Settings(["keyCode": 49, "keyMods": 6144]).hotKey == HotKey.standard && Settings(["keyCode": 49, "keyMods": 2560, "mode": "dark"]).hotKey == HotKey.standard, "old defaults move to the new one")
    check(Settings(["keyCode": 40, "keyMods": 256]).hotKey == HotKey(code: 40, mods: 256), "a chosen shortcut stays")
    var mine = Settings(); mine.hotKey = HotKey(code: 49, mods: 2560)
    check(Settings(mine.json) == mine, "and one chosen from now on stays, whatever it is")

    w.orderOut(nil)
    m.server.stop()
}
@MainActor private func clickFast(_ w: GlassPanel, _ x: CGFloat, _ y: CGFloat) async {
    mouse(w, .leftMouseDown, CGPoint(x: x, y: y)); try? await Task.sleep(for: .milliseconds(12)); mouse(w, .leftMouseUp, CGPoint(x: x, y: y)); try? await Task.sleep(for: .milliseconds(40))
}

/// The one thing that needs a real screen: that the keyboard goes to the widget and back. Shows it for about three seconds, and only when nobody is using the Mac.
@MainActor func liveChecks() async -> Int32 {
    guard await quiet() else { print("somebody is using the Mac, nothing was shown"); return 2 }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("grove-ui-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    guard let m = try? seeded(dir) else { return 1 }
    m.welcomed = true
    m.settings.widgetShown = true
    m.refresh()
    var bad: Int32 = 0
    func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { bad = 1 } }
    func wait() async { try? await Task.sleep(for: .milliseconds(350)) }
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let c = WidgetController(model: m), w = c.panel
    m.onSettings = { a, b in if a.widgetShown != b.widgetShown { c.show(b.widgetShown) } }
    c.show(true); await wait()
    check(w.isVisible && !w.isKeyWindow && NSScreen.screens.contains { $0.visibleFrame.contains(w.pane) }, "rests on the desktop without the keyboard")
    let small = w.pane
    c.raise(); await wait()
    check(w.isKeyWindow && w.firstResponder is NSTextView && w.level == .statusBar && NSScreen.screens.contains { $0.visibleFrame.contains(w.pane) }, "raised: has the keyboard, cursor in the add field, whole on the screen \(w.pane.size)")
    c.lower(); await wait()
    check(w.isVisible && !w.isKeyWindow && w.pane == small && w.level.rawValue < 0, "lowered: same place and size, keyboard given back")
    m.take(.widget); m.showWidget(); await wait()
    check(w.isKeyWindow && w.pane.width > small.width && w.level.rawValue < 0, "opened by its title: larger, still on the desktop, can be typed in")
    m.collapseWidget(); await wait()
    check(w.isVisible && !w.isKeyWindow && w.pane == small, "made small: keyboard given back")
    m.adding = true; await wait()
    check(w.isKeyWindow && w.firstResponder is NSTextView && w.pane.height > small.height && w.pane.maxY == small.maxY, "plus at rest: grows down, ready to type")
    m.adding = false; await wait()
    check(!w.isKeyWindow && w.pane == small, "and closes again")
    m.settings.widgetShown = false; await wait()
    check(!w.isVisible, "hidden")
    c.raise(); await wait()
    check(w.isVisible && w.isKeyWindow, "the shortcut brings a hidden widget")
    c.lower(); await wait()
    check(!w.isVisible, "and it hides again")
    check(NSWorkspace.shared.frontmostApplication?.processIdentifier == front, "the app in front stayed in front all along")
    m.server.stop()
    return bad
}

/// Speech that says and fails what the check wants, and counts how often the microphone was let go.
@MainActor private final class SteeredSpeech: SpeechSource {
    var onDevice = true, available = true, stops = 0
    var say: (String) -> Void = { _ in }, fail: (Trouble) -> Void = { _ in }
    func start(words: @escaping (String) -> Void, failed: @escaping (Trouble) -> Void) { (say, fail) = (words, failed) }
    func stop() { stops += 1 }
}

/// Ways of using the widget that once lost a series, a microphone or a page.
@MainActor func reviewChecks(_ check: @escaping (Bool, String) -> Void) async {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("grove-ui-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    guard let m = try? seeded(dir) else { return check(false, "seed") }
    m.welcomed = true
    m.refresh()
    let c = WidgetController(model: m)
    c.visible = false
    c.put(topLeft: NSPoint(x: -15000, y: -15000))
    func wait() async { try? await Task.sleep(for: .milliseconds(120)) }
    func added(_ text: String) -> Item {
        m.compose.text = text
        let old = Set(m.items.map(\.id))
        m.addCompose()
        return m.items.first { !old.contains($0.id) }!
    }
    func series(_ i: Item) -> [Item] { m.items.filter { m.store.records[$0.id]!["series"].string == i.id && $0.open } }

    // The day being looked at does not start a series on the wrong weekday. Today is Monday 28 December.
    m.take(.widget)
    m.expanded = true
    m.filter = .tomorrow
    m.adding = true
    check(added("Team call every monday").start?.day == Day("2026-12-28") || m.items.first { $0.title == "Team call" }?.deadline?.day == Day("2026-12-28"), "a weekly task starts on its own weekday: \(m.items.first { $0.title == "Team call" }.map { "\(String(describing: $0.start)) \(String(describing: $0.deadline))" } ?? "")")
    m.tab = .calendar
    m.day = Day("2027-01-07")! // a Thursday
    let gym = added("Gym every friday 7am")
    check(Deadlines.due(gym)?.day.weekday == 5, "and so in the calendar: \(String(describing: Deadlines.due(gym)))")
    m.tab = .tasks
    m.filter = .all

    // A chosen day moves start and deadline together.
    m.compose.text = "Report from tuesday 2pm due thursday 5pm"
    let typed = m.compose.draft(at: m.clock())!
    check(typed.start == Stamp("2026-12-29T14:00") && typed.deadline == Stamp("2026-12-31T17:00"), "both are read: \(typed)")
    m.compose.chosen = Stamp("2027-01-04")
    let moved = m.compose.draft(at: m.clock())!
    check(moved.start == Stamp("2027-01-02T14:00") && moved.deadline == Stamp("2027-01-04T17:00"), "both move: \(String(describing: moved.start)) \(String(describing: moved.deadline))")
    m.compose = Capture()

    // No date is for one occurrence only.
    let water = added("Stretch every day 8pm")
    m.setDue(water.id, nil)
    check(m.undo?.future == nil, "no date is not offered for future ones")
    m.applyToFuture()
    m.toggle(water.id)
    check(series(water).count == 1, "and the series goes on")
    if let next = series(water).first { m.setDue(next.id, m.now.day + 3) }
    check(m.undo?.future != nil, "a new day still is")

    // Bringing a finished repeat back.
    let walk = added("Journal every day 9pm")
    m.toggle(walk.id)
    check(series(walk).count == 1 && series(walk)[0].id != walk.id, "ticking makes the next one")
    m.undo = nil
    m.toggle(walk.id)
    check(series(walk).map(\.id) == [walk.id], "bringing it back takes the next one away: \(series(walk).map(\.id))")
    m.undoLast()
    check(series(walk).count == 1 && series(walk)[0].id != walk.id, "undo puts both as they were")
    m.edit(series(walk)[0].id, ["color": "red"])
    m.toggle(walk.id)
    check(series(walk).count == 2, "a next one that was changed stays")

    // A drag can be taken back.
    let order = m.rows.map(\.id)
    m.undo = nil
    m.move(order[4], to: 0, visible: order)
    check(m.rows[0].id == order[4] && m.undo != nil, "a drag offers Undo")
    m.undoLast()
    check(m.rows.map(\.id) == order, "which puts the row back")

    // Speech.
    var speech = SteeredSpeech()
    m.makeSpeech = { _ in speech = SteeredSpeech(); return speech }
    m.beginVoice()
    speech.say("buy milk tomorrow")
    speech.fail(.other("gone"))
    check(m.voice?.stage == .review && m.voice?.lines.count == 1, "an error after words keeps what was heard: \(String(describing: m.voice?.stage))")
    m.path = []
    check(m.voice?.lines.count == 1, "leaving the page keeps tasks under review")
    m.endVoice()
    m.beginVoice()
    speech.fail(.dictation)
    check(m.voice?.stage == .failed(.dictation), "an error without words is shown")
    m.endVoice()
    m.beginVoice()
    m.take(.panel)
    m.path = [.settings]
    check(m.voice == nil && speech.stops > 0, "going to Settings while listening lets the microphone go")
    m.path = []

    // Raised, and the person went to another app. The window here never has the keyboard, which is the same.
    c.raise()
    m.beginVoice()
    speech.say("buy milk tomorrow")
    await wait()
    check(c.raised, "it stays in front while listening")
    m.voice?.finish(at: m.clock())
    await wait()
    check(!c.raised && m.voice?.stage == .review, "then goes back to the desktop, with the tasks still to review")
    m.endVoice()
    c.raise()
    m.showPairing()
    await wait()
    check(c.raised && m.offered != nil, "it stays in front while pairing")
    m.hidePairing()
    await wait()
    check(!c.raised, "and goes back after it")

    // The menu bar panel's page is not the widget's to close.
    c.raise()
    m.take(.panel)
    m.path = [.settings]
    c.lower()
    check(m.path == [.settings], "sending the widget back leaves Settings open in the panel")
    m.path = []

    // Another time zone on the same day.
    let old = ProcessInfo.processInfo.environment["TZ"]
    func zone(_ z: String?) { if let z { setenv("TZ", z, 1) } else { unsetenv("TZ") }; tzset(); NSTimeZone.resetSystemTimeZone() }
    let late = Date(timeIntervalSince1970: 1_798_360_200) // 27 December 2026, 08:30 UTC
    m.store.write([.init(m.rows[0].id, "task", ["done": .string(Instant.text(late))])])
    let id = m.history.first { $0.item.done == Instant.text(late) }?.id, noon = Date(timeIntervalSince1970: 1_798_455_600) // 28th, 11:00 UTC
    m.clock = { noon }
    zone("Asia/Kolkata"); m.refresh()
    let here = m.history.first { $0.id == id }?.at.day
    zone("Pacific/Honolulu"); m.refresh()
    let there = m.history.first { $0.id == id }?.at.day
    check(here == Day("2026-12-27") && there == Day("2026-12-26") && m.now.day == Day("2026-12-28"), "finished days follow the time zone: \(String(describing: here)) \(String(describing: there)) \(m.now)")
    zone(old)
    m.server.stop()
}
