import AppKit
import GroveCore
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel!
    private var item: NSStatusItem!
    private var panel: PanelController!
    private var widget: WidgetController!
    private let hotKey = HotKeyCenter()

    func applicationDidFinishLaunching(_ n: Notification) {
        do { model = try AppModel(folder: AppModel.defaultFolder, live: ProcessInfo.processInfo.environment["GROVE_LOOPBACK"] == nil) } catch {
            let a = NSAlert()
            a.messageText = error is Store.Newer ? "Please update Grove" : "Grove could not open its task file"
            a.informativeText = "\(error.localizedDescription)\n\nYour tasks are in \(AppModel.defaultFolder.path)"
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
            return NSApp.terminate(nil)
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = item.button {
            b.image = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: "Grove")?.withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
            b.image?.isTemplate = true
            b.target = self
            b.action = #selector(clicked)
            b.sendAction(on: [.leftMouseDown, .rightMouseDown])
            b.setAccessibilityLabel("Grove")
        }
        panel = PanelController(model: model, item: item)
        widget = WidgetController(model: model)
        model.openPanel = { [weak self] in self?.panel.open() }
        model.closePanel = { [weak self] in self?.panel.close() }
        model.onSettings = { [weak self] old, new in self?.apply(old, new) }
        model.alerts.onDone = { [weak self] id in guard let m = self?.model, m.store.item(id)?.open == true else { return }; m.toggle(id) }
        model.alerts.onSnooze = { [weak self] id in _ = self?.model.store.snooze(id) } // does nothing for a task that is done or gone
        model.alerts.onOpen = { [weak self] id in guard let self else { return }; self.model.take(.widget); self.model.path = [.details(id)]; self.widget.raise(fresh: false) }
        apply(nil, model.settings)
        model.startSync()

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange, .NSCalendarDayChanged] {
            NotificationCenter.default.addObserver(self, selector: #selector(clockChanged), name: name, object: nil)
        }
        openAtLoginOnce()
        if !model.welcomed || model.message != nil { widget.raise(fresh: false) }
    }

    /// The widget should be there after a restart. Only for a new install, only once, and only from Applications: a copy that is
    /// started from Downloads would register a place it does not stay in.
    private func openAtLoginOnce() {
        guard ProcessInfo.processInfo.environment["GROVE_HOME"] == nil, !model.welcomed, model.store.meta("login") == nil,
              Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundlePath.contains("/Applications/") else { return }
        model.store.setMeta("login", "1")
        try? SMAppService.mainApp.register()
    }

    private func apply(_ old: Settings?, _ new: Settings) {
        if old?.mode != new.mode { NSApp.appearance = new.mode == .system ? nil : NSAppearance(named: new.mode == .dark ? .darkAqua : .aqua) }
        if old?.widgetShown != new.widgetShown { widget.show(new.widgetShown) }
        if old?.hotKey != new.hotKey, !hotKey.set(new.hotKey, { [weak self] in self?.shortcut() }) {
            let wanted = new.hotKey
            if let old, old.hotKey != wanted { model.settings.hotKey = old.hotKey }
            model.message = "\(wanted.label) is already used by macOS or another app. Choose a different shortcut in Settings."
        }
    }

    private func shortcut() {
        panel.close()
        widget.toggle()
    }

    @objc private func woke() { model.store.tidy(); model.wake() }
    @objc private func clockChanged() { DispatchQueue.main.async { MainActor.assumeIsolated { self.model.wake() } } }

    @objc private func clicked() {
        guard NSApp.currentEvent?.type == .rightMouseDown || NSApp.currentEvent?.modifierFlags.contains(.control) == true else { return panel.toggle() }
        panel.close()
        let m = NSMenu()
        func add(_ t: String, _ a: Selector, _ on: Bool = false) { let i = m.addItem(withTitle: t, action: a, keyEquivalent: ""); i.target = self; i.state = on ? .on : .off }
        add("Open Today", #selector(openToday))
        add("Bring Up Widget, \(model.settings.hotKey.label)", #selector(raiseWidget))
        add("Speak Tasks", #selector(speak))
        add("Show Desktop Widget", #selector(toggleWidget), model.settings.widgetShown)
        m.addItem(.separator())
        add("Settings", #selector(openSettings))
        m.addItem(withTitle: "Quit Grove", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: (item.button?.bounds.height ?? 22) + 5), in: item.button)
    }
    @objc private func openToday() { model.take(.panel); model.path = []; panel.open() }
    @objc private func raiseWidget() { panel.close(); widget.raise() }
    @objc private func speak() { model.take(.panel); model.beginVoice() }
    @objc private func toggleWidget() { model.settings.widgetShown.toggle() }
    @objc private func openSettings() { model.take(.panel); model.path = [.settings]; panel.open() }

    func applicationWillTerminate(_ n: Notification) { model?.settle(); model?.store.tidy() }
    func application(_ app: NSApplication, open urls: [URL]) { urls.first.map(model.open(url:)) }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows f: Bool) -> Bool { panel?.close(); widget?.raise(); return false }
}

@MainActor
public func runGrove() {
    let env = ProcessInfo.processInfo.environment
    // Two copies would fight over one task file.
    if env["GROVE_HOME"] == nil, let id = Bundle.main.bundleIdentifier,
       let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0 != .current }) {
        other.activate()
        return
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let d = AppDelegate()
    app.delegate = d
    app.mainMenu = editMenu()
    withExtendedLifetime(d) { app.run() }
}

/// Never visible, but Cut, Copy, Paste and Undo in text fields need it.
@MainActor
private func editMenu() -> NSMenu {
    let edit = NSMenu(title: "Edit")
    for (t, a, k) in [("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
        edit.addItem(withTitle: t, action: Selector(a), keyEquivalent: k)
    }
    let main = NSMenu(), i = NSMenuItem()
    i.submenu = edit
    main.addItem(NSMenuItem())
    main.addItem(i)
    return main
}
