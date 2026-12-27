import AppKit
import CoreImage.CIFilterBuiltins
import GroveCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var note: String?
    @State private var ask: Question?
    enum Question { case unpair, erase }

    var body: some View {
        PageHeader(title: "Settings")
        FittedScroll(cue: true) {
            VStack(alignment: .leading, spacing: 0) {
                group("Sync") {
                    SyncLine().padding(.horizontal, 8)
                    if model.sync.phones.count > 1 {
                        ForEach(model.sync.phones) { p in line(p.name) { Text(p.waiting == 0 ? "Up to date, \(model.sync.ago(p.seen))" : "\(p.waiting) waiting").type(12, digits: true).foregroundStyle(Color.inkMuted) } }
                    }
                    if model.sync.paired {
                        HStack(spacing: 2) {
                            Button("Pair another phone") { model.go(.pair) }.buttonStyle(QuietButton())
                            Button("Unpair") { ask = .unpair }.buttonStyle(QuietButton(tint: .attentionInk))
                        }
                    }
                    if ask == .unpair { confirm("Cut off every paired phone? Tasks stay on both devices.", "Unpair") { model.unpair() } }
                }
                group("Reminders") {
                    toggle("Alerts on this Mac", Binding(get: { model.alertsOn && !model.alertsBlocked }, set: { on in
                        model.settings.alerts = on
                        if on { model.alerts.check { if $0 == .unset { model.alerts.ask { _ in } } } }
                    }))
                    if model.alertsBlocked {
                        hint("macOS blocks notifications for Grove, so nothing rings on this Mac.")
                        Button("Open System Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=app.grove.mac")!) }.buttonStyle(QuietButton())
                    } else {
                        hint(model.sync.paired ? "Your phone rings by default. Turn this on to ring here too." : "Alerts for the reminders you set on a task.")
                    }
                    toggle("Quiet hours", $model.settings.quiet)
                    if model.settings.quiet {
                        line("From") { hour($model.settings.quietFrom) }
                        line("To") { hour($model.settings.quietTo) }
                        hint("Alerts wait until quiet hours end.")
                    }
                }
                group("Voice") {
                    line("Language") {
                        pick(Settings.voices.first { $0.0 == model.settings.voice }?.1 ?? model.settings.voice) {
                            ForEach(Settings.voices, id: \.0) { id, name in
                                Button(name) { model.settings.voice = id; model.settings.serverSpeechAllowed = false }
                            }
                        }
                    }
                }
                group("Desktop widget") {
                    toggle("Show on the desktop", $model.settings.widgetShown)
                    line("Size") { pick(model.settings.widgetLarge ? "Large, 8 tasks" : "Compact, 5 tasks") {
                        Button("Compact, 5 tasks") { model.settings.widgetLarge = false }
                        Button("Large, 8 tasks") { model.settings.widgetLarge = true }
                    } }
                    hint(model.settings.widgetShown ? "Drag it by its title. To keep a list off the small widget, open Lists." : "\(model.settings.hotKey.label) still brings it up, and so does opening Grove again.")
                }
                group("Appearance") {
                    line("Look") { pick(model.settings.mode.rawValue.capitalized) { ForEach(Settings.Mode.allCases, id: \.self) { m in Button(m.rawValue.capitalized) { model.settings.mode = m } } } }
                    line("Text size") { pick(sizes.first { $0.1 == model.settings.textScale }?.0 ?? "Custom") { ForEach(sizes, id: \.1) { s in Button(s.0) { model.settings.textScale = s.1 } } } }
                }
                group("This Mac") {
                    line("Shortcut for the widget") { HotKeyField(key: $model.settings.hotKey) }
                    toggle("Open at login", Binding(get: { login }, set: { on in
                        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() } catch { note = "macOS did not allow it. Move Grove to Applications and try again." }
                        login = SMAppService.mainApp.status == .enabled
                    }))
                    HStack(spacing: 2) {
                        Button("Export") { exportFile() }.buttonStyle(QuietButton())
                        Button("Import") { importFile() }.buttonStyle(QuietButton())
                        Button("Erase all tasks") { ask = .erase }.buttonStyle(QuietButton(tint: .attentionInk))
                    }
                    if ask == .erase { confirm("Erase every task on this Mac\(model.sync.paired ? " and unpair your phone" : "")? This cannot be undone. Tasks on your phone stay there.", "Erase") { model.eraseEverything() } }
                    if let note { hint(note) }
                    Button("Quit Grove") { NSApp.terminate(nil) }.buttonStyle(QuietButton(tint: .inkMuted))
                }
                // The author's credit. It is always shown: see LICENSE.
                group("About") {
                    line("Made by Anshul") {
                        HStack(spacing: 2) {
                            Button("GitHub") { open("https://github.com/anshu-l") }.buttonStyle(QuietButton())
                            Button("LinkedIn") { open("https://www.linkedin.com/in/anshul-kumar-singh-784539287/") }.buttonStyle(QuietButton())
                        }
                    }
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 16)
        }
    }

    private func open(_ address: String) {
        if let u = URL(string: address) { NSWorkspace.shared.open(u) }
    }

    private let sizes: [(String, Double)] = [("Standard", 1), ("Large", 1.15), ("Larger", 1.3)]

    private func group<C: View>(_ name: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(text: name).padding(.horizontal, 8).padding(.top, 18).padding(.bottom, 4)
            c()
        }
    }
    private func line<C: View>(_ name: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack { Text(name).type(14).foregroundStyle(Color.ink); Spacer(minLength: 12); c() }.padding(.horizontal, 8).frame(minHeight: 34)
    }
    private func toggle(_ name: String, _ on: Binding<Bool>) -> some View {
        line(name) { Toggle(name, isOn: on).labelsHidden().toggleStyle(SoftSwitch()) }
    }
    private func hint(_ t: String) -> some View {
        Text(t).type(12).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).padding(.bottom, 6)
    }
    private func pick<C: View>(_ value: String, @ViewBuilder _ c: () -> C) -> some View {
        Menu(content: c) {
            HStack(spacing: 5) { Text(value).type(13).lineLimit(1); Image(systemName: "chevron.up.chevron.down").type(9, .semibold) }.foregroundStyle(Color.inkMuted).frame(minHeight: 28).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
    private func hour(_ m: Binding<Int>) -> some View {
        pick(model.words.time(m.wrappedValue)) { ForEach(0..<24, id: \.self) { h in Button(model.words.time(h * 60)) { m.wrappedValue = h * 60 } } }
    }
    private func confirm(_ text: String, _ verb: String, _ act: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).type(13).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(verb) { ask = nil; act() }.buttonStyle(QuietButton(tint: .attentionInk, soft: true, size: 12))
                Button("Cancel") { ask = nil }.buttonStyle(QuietButton(tint: .inkMuted, size: 12))
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.quietFill, in: .soft(12)).padding(.vertical, 6)
    }

    /// The Grove panel floats above everything, so it steps down while a file dialog is open.
    private func ask(_ p: NSSavePanel) -> URL? {
        let ours = NSApp.windows.compactMap { $0 as? GlassPanel }.filter { $0.keyable && $0.isVisible }, levels = ours.map(\.level)
        for w in ours { w.level = .floating }
        defer { for (w, l) in zip(ours, levels) { w.level = l } }
        NSApp.activate(ignoringOtherApps: true)
        return p.runModal() == .OK ? p.url : nil
    }

    private func exportFile() {
        let p = NSSavePanel()
        p.nameFieldStringValue = "Grove \(model.now.day).json"
        p.allowedContentTypes = [.json]
        guard let u = ask(p) else { return }
        do { try model.store.exportJSON().write(to: u, options: .atomic); note = "Exported. The file is not encrypted." } catch { note = "Could not write that file." }
    }
    private func importFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json, .gzip]
        p.directoryURL = model.store.backupFolder
        guard let u = ask(p) else { return }
        do { note = "Imported \(try model.store.importJSON(Data(contentsOf: u))) records. Newer edits here were kept." } catch { note = "That file is not a Grove export. Nothing was changed." }
    }
}

struct PairView: View {
    @EnvironmentObject var model: AppModel
    @State private var known: Set<String> = []

    var body: some View {
        let new = model.sync.phones.first { !known.contains($0.id) }
        PageHeader(title: "Pair a phone")
        FittedScroll {
            VStack(alignment: .leading, spacing: 14) {
                if let new {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").type(30).foregroundStyle(Color.accentInk)
                        Text("Paired with \(new.name)").type(17, .medium).foregroundStyle(Color.ink)
                        Text("From now on both keep each other up to date whenever they are on the same Wi-Fi.").type(13).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center)
                        Button("Done") { model.path = [] }.buttonStyle(QuietButton(soft: true)).padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 40)
                } else {
                    Text("Open Grove on your phone, choose Pair, and scan this code. Both must be on the same Wi-Fi.").type(13).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                    ZStack {
                        if let l = model.pairLink, let q = QR.image(l) {
                            Image(nsImage: q).interpolation(.none).resizable().scaledToFit().padding(14)
                                .accessibilityLabel("Pairing code. Scan it with Grove on your phone.")
                        } else { ProgressView().controlSize(.small) }
                    }
                    .frame(width: 216, height: 216).background(.white, in: .soft(16)).frame(maxWidth: .infinity)
                    if let p = model.sync.problem { Text(p).type(12).foregroundStyle(Color.attentionInk) }
                    Text("The code is the key to your tasks, so do not share a picture of it. macOS may ask whether Grove may use the local network or accept connections. Allow both, or your phone cannot reach this Mac.")
                        .type(12).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 20)
        }
        .onAppear { known = Set(model.sync.phones.map(\.id)); model.showPairing() }
        .onDisappear { model.hidePairing() }
    }
}

enum QR {
    static func image(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let o = f.outputImage, let c = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(o, from: o.extent) else { return nil }
        return NSImage(cgImage: c, size: o.extent.size)
    }
}

/// Click, then press the new shortcut.
struct HotKeyField: View {
    @Binding var key: HotKey
    @State private var recording = false
    @State private var monitor: Any?
    var body: some View {
        Button { recording ? stop() : record() } label: {
            Text(recording ? "Press keys" : key.label).type(13, digits: true).foregroundStyle(recording ? Color.accentInk : Color.ink)
                .padding(.horizontal, 9).frame(minHeight: 28).background(Color.quietFill, in: .soft(8)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Shortcut, \(key.label)").accessibilityHint("Click, then press the new shortcut").onDisappear(perform: stop)
    }
    private func record() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if let k = HotKey(e) { key = k }
            stop()
            return nil
        }
    }
    private func stop() {
        recording = false
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
    }
}
