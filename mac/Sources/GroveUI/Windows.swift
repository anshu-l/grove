import AppKit
import Combine
import GroveCore
import SwiftUI

/// Takes the first click even when another app is in front.
final class HostView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    required init(rootView: V) {
        super.init(rootView: rootView)
        sizingOptions = []
        safeAreaRegions = []
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

public class GlassPanel: NSPanel {
    let glass: GlassView
    var keyable = true
    init(_ view: some View, radius: CGFloat, title: String) {
        glass = GlassView(content: HostView(rootView: view), radius: radius)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        self.title = title
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        contentView = glass
    }
    public override var canBecomeKey: Bool { keyable }

    /// The visible pane in screen coordinates.
    var pane: NSRect {
        get { frame.insetBy(dx: GlassView.margin, dy: GlassView.margin) }
        set { setFrame(newValue.insetBy(dx: -GlassView.margin, dy: -GlassView.margin), display: true) }
    }
    // The shadow margin may reach under the menu bar.
    public override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

// MARK: The menu bar panel

@MainActor
public final class PanelController: NSObject, NSWindowDelegate {
    public let panel: GlassPanel
    private let model: AppModel
    private weak var item: NSStatusItem?
    private var keys: Any?
    private var bag: Set<AnyCancellable> = []
    /// Seconds since start-up, so setting the clock back cannot block the icon.
    private var closedAt = -1000.0
    private var sinceClosed: Double { ProcessInfo.processInfo.systemUptime - closedAt }
    private static let page: CGFloat = 580

    public init(model: AppModel, item: NSStatusItem?) {
        self.model = model
        self.item = item
        var fit: (CGFloat) -> Void = { _ in }
        panel = GlassPanel(PanelView(fit: { fit($0) }).environmentObject(model), radius: 22, title: "Grove")
        super.init()
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.delegate = self
        panel.pane.size = NSSize(width: PanelView.width, height: 420)
        fit = { [weak self] d in self?.grow(d) }
        panel.glass.onSolid = { [weak model] on in if let model, model.solid != on { model.solid = on } }
        // AppKit puts the cursor in the first text field of a new page and selects it. Only typing pages want that.
        model.$path.receive(on: DispatchQueue.main).sink { [weak self] p in
            guard let self else { return }
            switch p.last {
            case .details, .voice, .list: self.panel.makeFirstResponder(nil)
            default: break
            }
            if p.last != nil { self.grow(0) }
        }.store(in: &bag)
    }

    public var isOpen: Bool { panel.isVisible }
    /// Right after a click on the icon closed the panel, the same click must not open it again.
    func toggle() { if isOpen { close() } else if sinceClosed > 0.25 { open() } }

    public func open() {
        if !isOpen {
            if sinceClosed > 90, model.voice == nil, model.offered == nil { model.path = model.path.isEmpty ? [] : model.path.last.map { [$0] } ?? [] }
            place(height: panel.pane.height)
            watchKeys()
            model.refresh()
            model.panelOpen = true
        }
        panel.makeKeyAndOrderFront(nil)
        if model.route == .today, model.welcomed { model.focusCapture += 1 } else if case .details = model.route { panel.makeFirstResponder(nil) }
    }

    public func close() {
        guard isOpen else { return }
        // Tasks waiting for a yes stay until they are added or cancelled. Anything else about voice ends, and the microphone with it.
        let reviewing = model.voice?.stage == .review
        if model.voice != nil, !reviewing { model.endVoice() }
        model.panelOpen = false
        closedAt = ProcessInfo.processInfo.systemUptime
        model.selection = nil
        if reviewing { model.settle() } else { model.path = [] }
        panel.orderOut(nil)
        keys.map(NSEvent.removeMonitor)
        keys = nil
    }

    private var screen: NSScreen { item?.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens[0] }

    private func place(height: CGFloat) {
        let area = screen.visibleFrame, w = PanelView.width * max(1, 1 + (model.settings.textScale - 1) * 0.6)
        var x = area.maxX - w - 12
        if let b = item?.button, let win = b.window { x = win.convertToScreen(b.convert(b.bounds, to: nil)).midX - w / 2 }
        x = min(max(x, area.minX + 8), area.maxX - w - 8)
        let h = min(height, area.height - 24)
        panel.pane = NSRect(x: x.rounded(), y: (area.maxY - 6 - h).rounded(), width: w.rounded(), height: h.rounded())
    }

    /// Today is as tall as its tasks. Other pages keep one height, so moving between them is calm.
    private func grow(_ d: CGFloat) {
        var details = false
        if case .details = model.route { details = true }
        let h = model.route == .today || details ? min(max(panel.pane.height + d, details ? 480 : 260), 680) : model.route == .voice ? 440 : PanelController.page
        guard abs(h - panel.pane.height) > 1 else { return }
        // Not inside the layout pass that reported it.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.fixed { self.panel.pane = NSRect(x: self.panel.pane.minX, y: self.panel.pane.maxY - h, width: self.panel.pane.width, height: h) } else { self.place(height: h) }
        }
    }
    /// Captures place the panel themselves.
    public var fixed = false
    public func put(topLeft p: NSPoint) { fixed = true; panel.pane = NSRect(x: p.x, y: p.y - panel.pane.height, width: PanelView.width * max(1, 1 + (model.settings.textScale - 1) * 0.6), height: panel.pane.height) }

    public func windowDidResignKey(_ n: Notification) {
        // Stay for file dialogs, permission questions while speaking, and the pairing code.
        if NSApp.modalWindow != nil || model.route == .voice || model.offered != nil || fixed { return }
        close()
    }

    // MARK: Keyboard

    private func watchKeys() {
        guard keys == nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.panel else { return e }
            return self.handle(e) ? nil : e
        }
    }

    /// True when the key was used.
    func handle(_ e: NSEvent) -> Bool {
        let text = panel.firstResponder as? NSTextView
        let free = text == nil || text!.string.isEmpty
        if text?.hasMarkedText() == true { return false }
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        if mods == .command {
            switch e.charactersIgnoringModifiers {
            case "z" where free && model.undo != nil: model.undoLast(); return true
            case "f": model.path = [.search]; return true
            case ",": model.path = [.settings]; return true
            case "n": model.path = []; model.focusCapture += 1; return true
            case "w": close(); return true
            default: return false
            }
        }
        guard mods.isEmpty else { return false }
        if e.keyCode == 53 { escape(); return true }
        guard model.route == .today, free else { return false }
        switch e.keyCode {
        case 125: step(1); return true
        case 126: step(-1); return true
        case 49: if let s = model.selection { let next = neighbour(1) ?? neighbour(-1); model.toggle(s); model.selection = next; return true }
        case 36, 76: if let s = model.selection { model.go(.details(s)); return true }
        default: break
        }
        return false
    }

    private func escape() {
        if model.voice?.stage == .review { close() }
        else if model.voice != nil { model.endVoice() }
        else if model.pendingDelete != nil { model.pendingDelete = nil }
        else if !model.path.isEmpty { model.back() }
        else if !model.capture.text.isEmpty { model.capture = Capture() }
        else if model.selection != nil { model.selection = nil }
        else { close() }
    }

    private var rows: [String] { model.agenda.order.filter { id in model.overdueOpen || !model.agenda.overdue.contains { $0.id == id } } }
    private func neighbour(_ d: Int) -> String? {
        guard let s = model.selection, let i = rows.firstIndex(of: s), rows.indices.contains(i + d) else { return nil }
        return rows[i + d]
    }
    private func step(_ d: Int) {
        if model.selection == nil { model.selection = d > 0 ? rows.first : rows.last } else if let n = neighbour(d) { model.selection = n } else if d < 0 { model.selection = nil }
        if let s = model.selection, let i = model.item(s) {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: i.title, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }
}

// MARK: The desktop widget

@MainActor
public final class WidgetController: NSObject, NSWindowDelegate {
    public let panel: GlassPanel
    private let model: AppModel
    private var placing = false
    private var size = NSSize(width: WidgetView.width, height: 180)

    public init(model: AppModel) {
        self.model = model
        var sized: (CGSize) -> Void = { _ in }
        panel = GlassPanel(WidgetView().fixedSize().background(GeometryReader { g in
            Color.clear.onAppear { sized(g.size) }.onChange(of: g.size) { _, s in sized(s) }
        }).environmentObject(model), radius: 22, title: "Grove deadlines")
        super.init()
        panel.keyable = false
        // Just above the desktop icons, below every normal window, and still there on every Space.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.delegate = self
        sized = { [weak self] s in
            DispatchQueue.main.async { guard let self, self.size != s else { return }; self.size = s; self.place() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
    }

    public func show(_ on: Bool) {
        guard on else { return panel.orderOut(nil) }
        place()
        panel.orderFrontRegardless()
    }

    private static func id(_ s: NSScreen) -> String {
        let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        return CGDisplayCreateUUIDFromDisplayID(n).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? "\(n)"
    }

    /// Back to where it was left, or the top left corner. If that screen is gone it waits on the main one.
    private func place() {
        guard !fixed else { return put(topLeft: NSPoint(x: panel.pane.minX, y: panel.pane.maxY)) }
        let saved = model.store.meta("widget").flatMap { try? JSON.parse(Data($0.utf8)) } ?? .null
        let screen = NSScreen.screens.first { WidgetController.id($0) == saved["screen"].string } ?? NSScreen.screens.first ?? NSScreen.main!
        let area = screen.visibleFrame
        var x = area.minX + 20, top = area.maxY - 20
        if let dx = saved["x"].double, let dy = saved["top"].double { x = screen.frame.minX + dx; top = screen.frame.maxY - dy }
        x = min(max(x, area.minX + 8), area.maxX - size.width - 8)
        top = min(max(top, area.minY + size.height + 8), area.maxY - 8)
        placing = true
        panel.pane = NSRect(x: x.rounded(), y: (top - size.height).rounded(), width: size.width, height: size.height)
        placing = false
    }

    public func windowDidMove(_ n: Notification) {
        guard !placing, !fixed, let s = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: panel.pane.midX, y: panel.pane.midY)) }) else { return }
        let p = panel.pane
        model.store.setMeta("widget", JSON.object(["screen": .string(WidgetController.id(s)), "x": .number(p.minX - s.frame.minX), "top": .number(s.frame.maxY - p.maxY)]).text)
    }

    public private(set) var fixed = false
    public func put(topLeft p: NSPoint) { fixed = true; panel.pane = NSRect(x: p.x, y: p.y - size.height, width: size.width, height: size.height) }
}
