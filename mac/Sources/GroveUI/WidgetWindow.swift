import AppKit
import Combine
import GroveCore
import SwiftUI

/// The widget's window. It rests on the desktop behind everything, grows in place when opened, and the shortcut brings it to the front.
@MainActor
public final class WidgetController: NSObject, NSWindowDelegate {
    public let panel: GlassPanel
    private let model: AppModel
    private let size = WidgetSize()
    private var rest = NSSize(width: RestingWidget.width, height: 220)
    private var bag: Set<AnyCancellable> = []
    private var keys: Any?
    /// In front of the other windows, because the shortcut was pressed.
    public private(set) var raised = false
    /// Whether it was open before it was raised, to go back to.
    private var wasOpen = false
    /// Lost the keyboard to a question from macOS about the microphone, not to another app.
    private var asked = false
    /// Off in checks, where nothing may appear on screen.
    var visible = true

    private static let desktop = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    private static let resting: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

    public init(model: AppModel) {
        self.model = model
        panel = GlassPanel(WidgetView(size: size).environmentObject(model), radius: 22, title: "Grove deadlines")
        super.init()
        panel.keyable = false
        // Just above the desktop icons, below every normal window, and still there on every Space.
        panel.level = WidgetController.desktop
        panel.collectionBehavior = WidgetController.resting
        panel.delegate = self
        size.rest = { [weak self] s in
            // Not inside the layout pass that reported it.
            DispatchQueue.main.async { guard let self, self.rest != s else { return }; self.rest = s; if !self.model.expanded { self.place(grow: false) } }
        }
        panel.glass.onSolid = { [weak model] on in if let model, model.solid != on { model.solid = on } }
        model.showWidget = { [weak self] in self?.open() }
        model.raiseWidget = { [weak self] in self?.raise(fresh: false) }
        model.collapseWidget = { [weak self] in self?.collapse() }
        model.stepAside = { [weak self] in self?.settle(open: true) }
        model.$adding.combineLatest(model.$expanded).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reach() }.store(in: &bag)
        model.$path.receive(on: DispatchQueue.main).sink { [weak self] p in
            guard let self, self.model.stage == .widget else { return }
            // AppKit puts the cursor in the first text field of a new page and selects it.
            switch p.last { case .details, .voice, .list: self.panel.makeFirstResponder(nil); default: break }
        }.store(in: &bag)
        // It stayed in front without the keyboard for one of these. When that ends, or its page moved to the panel, it goes back.
        model.$voice.map { $0.map { $0.$stage.map { _ in }.eraseToAnyPublisher() } ?? Just(()).eraseToAnyPublisher() }.switchToLatest()
            .combineLatest(model.$offered.map { _ in }, model.$stage.map { _ in }).receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self, self.raised, !self.panel.isKeyWindow, !self.busy else { return }
                if self.asked, self.model.stage == .widget { self.asked = false; self.panel.makeKey() } else { self.lower() }
            }.store(in: &bag)
        // Text left from before is not selected as a whole, or the next key would replace it.
        model.$focusAdd.dropFirst().delay(for: .milliseconds(30), scheduler: DispatchQueue.main).sink { [weak self] _ in
            guard let t = self?.panel.firstResponder as? NSTextView, t.selectedRange().length == t.string.utf16.count else { return }
            t.setSelectedRange(NSRange(location: t.string.utf16.count, length: 0))
        }.store(in: &bag)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place(grow: false) }
        }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.panel else { return e }
            return self.handle(e) ? nil : e
        }
    }

    public func show(_ on: Bool) {
        if on { place(grow: false); if visible { panel.orderFrontRegardless() } } else if !raised { model.adding = false; model.expanded = false; panel.orderOut(nil) }
    }

    /// The resting widget never takes the keyboard from the app in front. Open, or with its add field, it can.
    private func reach() {
        let can = model.expanded || model.adding, had = panel.keyable
        panel.keyable = can
        guard visible, panel.isVisible else { return }
        if can, !had { panel.makeKey(); if model.adding { model.focusAdd += 1 } } else if !can, panel.isKeyWindow { giveBack() }
    }
    /// A window that only sinks to the desktop would keep the keyboard. Taking it off for a moment returns it to the app in front.
    private func giveBack() {
        panel.orderOut(nil)
        if model.settings.widgetShown { panel.orderFrontRegardless() }
    }

    // MARK: Open, raise and back

    private func open() {
        model.expanded = true
        panel.keyable = true
        place(grow: true)
        guard visible else { return }
        // A hidden widget has no place on the desktop to be seen at.
        if !model.settings.widgetShown, !raised { return raise(fresh: false) }
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    /// `fresh`: start at the list with the add field ready. Otherwise the page that asked for it stays.
    public func raise(fresh: Bool = true) {
        if !raised { wasOpen = model.expanded }
        raised = true
        asked = false
        model.take(.widget)
        if fresh, model.voice == nil {
            model.path = []
            model.tab = .tasks
            model.completed = false
            model.adding = true
        } else if model.voice != nil { model.path = [.voice] }
        model.expanded = true
        model.refresh()
        model.alerts.check()
        panel.keyable = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        place(grow: panel.isVisible)
        guard visible else { return }
        panel.makeKeyAndOrderFront(nil)
        if model.adding, model.path.isEmpty { model.focusAdd += 1 }
    }

    public func toggle() { raised ? lower() : raise() }

    /// Back to the desktop, as it was before.
    public func lower() {
        guard raised else { return }
        guard model.stage == .widget else { return settle(open: wasOpen) } // the pages are the panel's by now
        // Tasks waiting for a yes stay. Anything else about voice ends, and the microphone with it.
        let reviewing = model.voice?.stage == .review
        if model.voice != nil, !reviewing { model.endVoice() }
        if reviewing { model.settle() } else { model.path = [] }
        settle(open: wasOpen)
    }

    /// Leaves the front. What is on the page stays if it stays open.
    private func settle(open: Bool) {
        let was = raised
        raised = false
        model.pick = nil
        if !open { model.adding = false; model.expanded = false; panel.keyable = false }
        panel.level = WidgetController.desktop
        panel.collectionBehavior = WidgetController.resting
        place(grow: false)
        guard visible, was else { return }
        if !model.settings.widgetShown { panel.orderOut(nil) } else if panel.isKeyWindow { giveBack() } else { panel.orderFrontRegardless() }
    }

    private func collapse() {
        wasOpen = false
        if raised { return lower() }
        if model.stage == .widget {
            if model.voice != nil, model.voice?.stage != .review { model.endVoice() }
            if model.voice == nil { model.path = [] }
        }
        model.pick = nil
        model.adding = false
        model.expanded = false
        place(grow: true)
    }

    public func windowDidResignKey(_ n: Notification) {
        guard raised, !fixed else { return }
        if busy { asked = model.voice?.stage == .listening && AppleSpeech.asking } else { lower() }
    }
    /// Stay for file dialogs, permission questions while speaking, and the pairing code.
    private var busy: Bool { NSApp.modalWindow != nil || (model.stage == .widget && (model.offered != nil || model.voice?.stage == .listening)) }

    // MARK: Place

    private static func id(_ s: NSScreen) -> String {
        let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        return CGDisplayCreateUUIDFromDisplayID(n).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? "\(n)"
    }

    /// Where the pane goes: at its top left corner as saved, moved only as far as needed to be on the screen in full.
    static func frame(_ s: NSSize, topLeft p: NSPoint, in area: NSRect) -> NSRect {
        let x = max(min(p.x, area.maxX - s.width - 8), area.minX + 8), top = min(max(p.y, area.minY + s.height + 8), area.maxY - 8)
        return NSRect(x: x.rounded(), y: (top - s.height).rounded(), width: s.width, height: s.height)
    }
    static func full(_ scale: CGFloat, in area: NSRect) -> NSSize {
        NSSize(width: min(520 * scale, area.width - 16).rounded(), height: min(660 * scale, area.height - 16).rounded())
    }

    /// Back to where it was left, or the top left corner. If that screen is gone it waits on the main one.
    private func place(grow: Bool) {
        panel.dragged = false
        let saved = model.store.meta("widget").flatMap { try? JSON.parse(Data($0.utf8)) } ?? .null
        guard let screen = NSScreen.screens.first(where: { WidgetController.id($0) == saved["screen"].string }) ?? NSScreen.screens.first else { return }
        let area = fixed ? NSRect(x: -20000, y: -20000, width: 40000, height: 40000) : screen.visibleFrame
        var p = NSPoint(x: area.minX + 20, y: area.maxY - 20)
        if fixed { p = NSPoint(x: panel.pane.minX, y: panel.pane.maxY) } else if let dx = saved["x"].double, let dy = saved["top"].double { p = NSPoint(x: screen.frame.minX + dx, y: screen.frame.maxY - dy) }
        let full = WidgetController.full(WidgetView.scale(model), in: screen.visibleFrame)
        if size.full != full { size.full = full }
        let f = WidgetController.frame(model.expanded ? full : rest, topLeft: p, in: area)
        guard f != panel.pane else { return }
        if grow, visible, panel.isVisible, !fixed, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.18
                c.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(f.insetBy(dx: -GlassView.margin, dy: -GlassView.margin), display: true)
            }
        } else { panel.pane = f }
    }

    public func windowDidMove(_ n: Notification) {
        guard panel.dragged, !fixed, let s = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: panel.pane.midX, y: panel.pane.midY)) }) else { return }
        let p = panel.pane
        model.store.setMeta("widget", JSON.object(["screen": .string(WidgetController.id(s)), "x": .number(p.minX - s.frame.minX), "top": .number(s.frame.maxY - p.maxY)]).text)
    }

    /// Captures place the widget themselves.
    public private(set) var fixed = false
    public func put(topLeft p: NSPoint) { fixed = true; panel.pane = NSRect(x: p.x, y: p.y - rest.height, width: rest.width, height: rest.height); place(grow: false) }

    // MARK: Keyboard

    /// True when the key was used.
    func handle(_ e: NSEvent) -> Bool {
        let text = panel.firstResponder as? NSTextView
        let free = text == nil || text!.string.isEmpty
        if text?.hasMarkedText() == true { return false }
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift]), page = !model.path.isEmpty
        if mods == .command {
            switch e.charactersIgnoringModifiers {
            case "z" where free && model.undo != nil: model.undoLast(); return true
            case "f": model.openInWidget(.search); return true
            case ",": model.openInWidget(.settings); return true
            case "n": model.path = []; model.adding = true; model.focusAdd += 1; return true
            case "1", "2", "3": model.path = []; model.tab = Tab.allCases[Int(e.charactersIgnoringModifiers!)! - 1]; return true
            case "w": collapse(); return true
            default: return false
            }
        }
        if mods.isEmpty, e.keyCode == 53 { escape(); return true }
        guard model.expanded, !page, free else { return false }
        if model.tab == .mine, mods.isEmpty, text == nil, let d = [123: -7, 124: 7, 125: 1, 126: -1][Int(e.keyCode)] {
            let next = model.heatDay + d
            if next <= model.now.day { model.heatDay = next }
            return true
        }
        guard model.tab == .tasks, !model.completed else { return false }
        let rows = model.rows.filter { Deadlines.shows(model.filter, $0, model.now) }.map(\.id), at = model.pick.flatMap(rows.firstIndex)
        if mods == .option, let at, let p = model.pick, e.keyCode == 125 || e.keyCode == 126 { model.move(p, to: at + (e.keyCode == 125 ? 1 : -1), visible: rows); return true }
        guard mods.isEmpty else { return false }
        switch e.keyCode {
        case 125: pick(at.map { min($0 + 1, rows.count - 1) } ?? 0, rows); return true
        case 126: if at == 0 { model.pick = nil } else { pick(at.map { $0 - 1 } ?? rows.count - 1, rows) }; return true
        case 49: if let p = model.pick, let at { model.toggle(p); let left = rows.filter { $0 != p }; model.pick = left.isEmpty ? nil : left[min(at, left.count - 1)]; return true }
        case 36, 76: if let p = model.pick { model.openInWidget(.details(p)); return true }
        default: break
        }
        return false
    }
    private func pick(_ n: Int, _ rows: [String]) {
        guard rows.indices.contains(n) else { return }
        model.pick = rows[n]
        if let i = model.item(rows[n]) { NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: i.title, .priority: NSAccessibilityPriorityLevel.high.rawValue]) }
    }

    private func escape() {
        if model.voice?.stage == .review { collapse() }
        else if model.voice != nil { model.endVoice() }
        else if model.pendingDelete != nil { model.pendingDelete = nil }
        else if !model.path.isEmpty { model.back() }
        else if model.adding, !model.compose.text.isEmpty { model.compose = Capture() }
        else if model.pick != nil { model.pick = nil }
        else if raised { lower() }
        else if model.adding { model.adding = false }
        else { collapse() }
    }
}
