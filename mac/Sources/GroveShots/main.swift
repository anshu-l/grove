import AppKit
import GroveCore
@testable import GroveUI

// Shows Grove's own windows over a generated backdrop and saves what is on screen, so the blur is the real one.
// Usage: GroveShots <folder> [name ...], or GroveShots --check for keyboard and page checks without any window on screen.
// Uses a throwaway task file, and never captures anything but its own windows.

typealias Region = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
let region = unsafeBitCast(dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage")!, to: Region.self)

/// True if this process owns every window over the backdrop, down to the backdrop itself.
@MainActor func alone(_ back: NSWindow, _ r: CGRect) -> Bool {
    for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [] {
        let own = w[kCGWindowOwnerPID as String] as? Int32 == getpid()
        if own, w[kCGWindowNumber as String] as? Int == back.windowNumber { return true }
        if !own, let b = CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! CFDictionary), b.width * b.height > 4, b.intersects(r) { // macOS keeps a one-pixel marker near the pointer
            print("    in the way: \(w[kCGWindowOwnerName as String] as? String ?? "?"), layer \(w[kCGWindowLayer as String] ?? "?")")
            return false
        }
    }
    return false
}

func pixels(_ im: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
    var d = [UInt8](repeating: 0, count: w * h * 4)
    CGContext(data: &d, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        .draw(im, in: CGRect(x: 0, y: 0, width: w, height: h))
    return d
}

/// Grabs the backdrop's area. The window list alone is not proof: the display can change (another Space, a full-screen app) between
/// asking and grabbing. So the grab is compared with the backdrop we drew, everywhere outside our panes, and is dropped unseen if it differs.
@MainActor func capture(_ back: NSWindow, _ panes: [NSRect], to: URL) -> String {
    let f = back.frame, screen = NSScreen.screens[0].frame.height
    let r = CGRect(x: f.minX, y: screen - f.maxY, width: f.width, height: f.height)
    guard CGPreflightScreenCaptureAccess(), alone(back, r) else { return "refused, not only our windows" }
    guard let im = region(r, 1, 0, 0)?.takeRetainedValue(), alone(back, r) else { return "refused, not only our windows" }
    let v = back.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: rep)
    let w = Int(f.width) / 4, h = Int(f.height) / 4
    let got = pixels(im, w, h), want = pixels(rep.cgImage!, w, h)
    var bad = 0, all = 0, frame = 0, frameBad = 0
    func same(_ x: Int, _ y: Int, _ i: Int, _ j: Int) -> Bool {
        let a = (y * w + x) * 4, b = (min(max(j, 0), h - 1) * w + min(max(i, 0), w - 1)) * 4
        return (0..<3).allSatisfy { abs(Int(got[a + $0]) - Int(want[b + $0])) <= 40 }
    }
    for y in 0..<h { for x in 0..<w {
        let p = NSPoint(x: f.minX + CGFloat(x * 4) + 2, y: f.maxY - CGFloat(y * 4) - 2)
        if panes.contains(where: { $0.insetBy(dx: -GlassView.margin, dy: -GlassView.margin).contains(p) }) { continue }
        all += 1
        // One sample of slack for sharp edges inside; none in the frame, away from its joints.
        if !(-1...1).contains(where: { j in (-1...1).contains { same(x, y, x + $0, y + j) } }) { bad += 1 }
        let across = min(x, w - 1 - x), up = min(y, h - 1 - y), along = up < 3 ? x : h - 1 - y
        if min(across, up) == 1 || min(across, up) == 2, max(across, up) > 4, (2...5).contains(along % 8) { frame += 1; if !same(x, y, x, y) { frameBad += 1 } }
    } }
    guard all > 1000, frame > 300, frameBad == 0, Double(bad) / Double(all) < 0.02 else { return "dropped, \(bad * 100 / max(all, 1))% of the backdrop and \(frameBad) of \(frame) frame points differ" }
    let k = CGFloat(im.width) / f.width, cut = BackdropView.edge * k
    guard let im = im.cropping(to: CGRect(x: cut, y: cut, width: CGFloat(im.width) - 2 * cut, height: CGFloat(im.height) - 2 * cut)) else { return "could not crop" }
    do { try NSBitmapImageRep(cgImage: im).representation(using: .png, properties: [:])!.write(to: to) } catch { return "\(error)" }
    return "saved"
}

final class ScriptedSpeech: SpeechSource {
    var onDevice = true, available = true
    let text: String
    init(_ t: String) { text = t }
    func start(words: @escaping (String) -> Void, failed: @escaping (String) -> Void) { words(text) }
    func stop() {}
}

@MainActor func seeded(_ dir: URL, long: Bool = false, empty: Bool = false) throws -> AppModel {
    let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 10, minute: 20))!
    let m = try AppModel(folder: dir, clock: { now }, live: false)
    m.whereabouts = { (["192.168.1.20"], "MacBook") }
    if empty { return m }
    m.welcomed = true
    let s = m.store
    s.nowMs = { Int(now.timeIntervalSince1970 * 1000) }
    func t(_ title: String, _ start: String? = nil, _ due: String? = nil, _ list: String? = nil, high: Bool = false, minutes: Int? = nil) -> String {
        var d = Draft(title: title)
        d.start = start.flatMap(Stamp.init); d.deadline = due.flatMap(Stamp.init); d.list = list; d.high = high; d.duration = minutes
        return s.add([d], now: now).ids[0]
    }
    _ = t("Return the library books", nil, "2026-12-27T18:00", "Home")
    _ = t("Sort the photos", "2026-12-26", nil, "Home")
    _ = t(long ? "Call the electrician about the flickering kitchen lights and ask whether the whole circuit needs replacing" : "Call the electrician", "2026-12-28T11:00", nil, "Home")
    let r = t("Send the project report", "2026-12-28T14:00", "2026-12-28T17:00", "Work", high: true, minutes: 45)
    for x in ["Check the numbers", "Write the summary", "Ask for a review"] { _ = s.addStep(r, x) }
    if let first = s.steps(r).first { _ = s.edit { $0.set(first.id, "step", ["done": true]) } }
    s.change(r, ["notes": "Keep it to two pages. The figures are in the shared folder."])
    _ = t("Evening walk", "2026-12-28T18:30", nil, nil, minutes: 30)
    _ = t("Water the plants", "2026-12-28", nil, "Home")
    _ = t(long ? "Submit the annual insurance renewal paperwork with every supporting document" : "Renew car insurance", nil, "2026-12-29T12:00", "Home")
    _ = t("Book train tickets", nil, "2026-12-30")
    _ = t("Pay rent", nil, "2027-01-04", "Home")
    m.toggle(t("Reply to Meera", "2026-12-28T09:00"))
    m.undo = nil
    m.refresh()
    return m
}

struct Shot { var name: String, back: Backdrop, dark: Bool, solid = false, bare = false, make: @MainActor (URL) throws -> AppModel }

@MainActor func pages() -> [Shot] {
    func report(_ m: AppModel) -> String { m.items.first { $0.title == "Send the project report" }!.id }
    var a: [Shot] = []
    func both(_ n: String, solid: Bool = false, _ make: @escaping @MainActor (URL) throws -> AppModel) {
        a.append(Shot(name: n + "-light", back: .dawn, dark: false, solid: solid, make: make))
        a.append(Shot(name: n + "-dark", back: .night, dark: true, solid: solid, make: make))
    }
    for b in Backdrop.allCases { for d in [false, true] { a.append(Shot(name: "today-\(b)-\(d ? "dark" : "light")", back: b, dark: d) { try seeded($0) }) } }
    for b in Backdrop.allCases { for d in [false, true] { a.append(Shot(name: "contrast-\(b)-\(d ? "dark" : "light")", back: b, dark: d, bare: true) { try seeded($0) }) } }
    both("details") { let m = try seeded($0); m.path = [.details(report(m))]; return m }
    both("voice") {
        let m = try seeded($0)
        m.makeSpeech = { _ in ScriptedSpeech("pay electricity bill tomorrow by 5 pm and call mum at 7 pm and buy milk") }
        m.beginVoice()
        m.voice?.finish(at: m.clock())
        return m
    }
    both("listening") { let m = try seeded($0); m.makeSpeech = { _ in ScriptedSpeech("Pay electricity bill tomorrow by five") }; m.beginVoice(); return m }
    both("capture") { let m = try seeded($0); m.capture.text = "Dentist friday 4pm for 30 min #home !"; return m }
    both("undo") { let m = try seeded($0); m.toggle(m.agenda.order.last!); return m }
    both("repeat") { let m = try seeded($0); m.capture.text = "Gym every day 7pm"; m.addCapture(); m.undo = nil; let g = m.items.first { $0.title == "Gym" }!.id; m.path = [.details(g)]; m.edit(g, ["duration": 60]); m.path = []; return m }
    for (n, r) in [("more", Route.more), ("upcoming", .upcoming), ("all", .all), ("search", .search), ("done", .done), ("reorder", .reorder), ("lists", .lists), ("settings", .settings), ("pair", .pair)] {
        both(n) { let m = try seeded($0); m.path = [.more, r]; return m }
    }
    both("focus") { let m = try seeded($0); m.start(report(m)); return m }
    both("empty") { try seeded($0, empty: true) }
    both("solid", solid: true) { try seeded($0) }
    both("long") { try seeded($0, long: true) }
    both("large-text") { let m = try seeded($0, long: true); m.settings.textScale = 1.3; m.settings.widgetLarge = true; return m }
    return a
}

/// Lowest contrast of each text colour against every pixel of the empty pane, with and without the lighter card on top.
@MainActor func contrast(_ file: URL, _ back: NSRect, _ pane: NSRect, dark: Bool) -> String {
    guard let im = NSBitmapImageRep(data: (try? Data(contentsOf: file)) ?? Data())?.cgImage else { return "no picture" }
    let w = Int(back.width), h = Int(back.height), d = pixels(im, w, h)
    func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    func lum(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b) }
    var colours: [(String, NSColor)] = []
    var cover: [NSColor] = []
    NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
        colours = [("text", Ink.text), ("muted", Ink.muted), ("accent", Ink.accent), ("attention", Ink.attention)].map { ($0.0, $0.1.usingColorSpace(.sRGB)!) }
        cover = [NSColor.clear, Ink.card, Ink.field, Ink.fillStrong].map { $0.usingColorSpace(.sRGB)! }
    }
    return colours.map { name, c in
        let l = lum(c.redComponent, c.greenComponent, c.blueComponent)
        var worst = 99.0
        for y in stride(from: Int(back.maxY - pane.maxY) + 12, to: Int(back.maxY - pane.minY) - 12, by: 4) { for x in stride(from: Int(pane.minX - back.minX) + 12, to: Int(pane.maxX - back.minX) - 12, by: 4) {
            let p = (0..<3).map { Double(d[(y * w + x) * 4 + $0]) / 255 }
            for o in cover {
                let a = o.alphaComponent, m = lum(p[0] * (1 - a) + o.redComponent * a, p[1] * (1 - a) + o.greenComponent * a, p[2] * (1 - a) + o.blueComponent * a)
                worst = min(worst, (max(l, m) + 0.05) / (min(l, m) + 0.05))
            }
        } }
        return "\(name) \(String(format: "%.1f", worst))"
    }.joined(separator: ", ")
}

/// The person at this Mac may be working: wait for a pause of 15 s before covering part of the screen, for at most 9 minutes.
var patience = 540
@MainActor func quiet() async -> Bool {
    while CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!) < 15 {
        patience -= 1
        if patience < 0 { return false }
        try? await Task.sleep(for: .seconds(1))
    }
    return true
}

@MainActor func run() async {
    let args = CommandLine.arguments.dropFirst()
    guard let out = args.first.map({ URL(fileURLWithPath: $0) }) else { return print("Usage: GroveShots <folder> [name ...]") }
    let want = args.dropFirst()
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    Hover.off = true
    let area = NSScreen.screens[0].visibleFrame, size = NSSize(width: 912, height: 764)
    for s in pages() where want.isEmpty || want.contains(where: { s.name.hasPrefix($0) }) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("grove-shots-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        guard await quiet() else { return print("The Mac stayed in use. Stopped before \(s.name).") }
        guard let m = try? s.make(dir) else { print(s.name, "could not be made"); continue }
        NSApp.appearance = NSAppearance(named: s.dark ? .darkAqua : .aqua)
        let back = NSWindow(contentRect: NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height).integral, styleMask: .borderless, backing: .buffered, defer: false)
        let v = BackdropView()
        v.kind = s.back
        back.contentView = v
        back.isReleasedWhenClosed = false
        back.level = NSWindow.Level(2000)
        let panel = PanelController(model: m, item: nil), widget = WidgetController(model: m)
        for w in [panel.panel, widget.panel] { w.level = NSWindow.Level(2001); w.glass.forceSolid = s.solid }
        for w in [panel.panel, widget.panel, back] { w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; w.ignoresMouseEvents = true }
        widget.put(topLeft: NSPoint(x: back.frame.minX + 64, y: back.frame.maxY - 60))
        panel.put(topLeft: NSPoint(x: back.frame.maxX - PanelView.width * (m.settings.textScale > 1 ? 1.18 : 1) - 64, y: back.frame.maxY - 48))
        for w in [back, widget.panel, panel.panel] { w.orderFrontRegardless() }
        try? await Task.sleep(for: .milliseconds(900))
        if s.bare { panel.panel.glass.content.isHidden = true; try? await Task.sleep(for: .milliseconds(150)) }
        print(s.name, capture(back, [panel.panel.pane, widget.panel.pane], to: out.appendingPathComponent(s.name + ".png")))
        if s.bare { print("   ", contrast(out.appendingPathComponent(s.name + ".png"), back.frame.insetBy(dx: BackdropView.edge, dy: BackdropView.edge), panel.panel.pane, dark: s.dark)) }
        for w in [panel.panel, widget.panel, back] { w.orderOut(nil) }
        m.server.stop()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in if CommandLine.arguments.dropFirst().first == "--check" { exit(uiChecks()) }; await run(); exit(0) }
    app.run()
}
