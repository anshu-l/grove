import GroveCore
import SwiftUI

struct VoiceView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var voice: VoiceSession
    @State private var editing: UUID?

    var body: some View {
        HStack {
            Spacer()
            Button("Cancel") { model.endVoice() }.buttonStyle(QuietButton()).padding(.trailing, -8)
        }
        .padding(.horizontal, 20).padding(.top, 14)
        switch voice.stage {
        case .ready: ready
        case .consent: consent
        case .listening: listening
        case .review: review
        case .failed(let why): failed(why)
        }
    }

    private func bottom<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 6, content: c).padding(.horizontal, 20).padding(.bottom, 14)
    }
    private func type() { model.endVoice(); model.typeInstead() }

    private var listening: some View {
        VStack(spacing: 0) {
            Image(systemName: "mic.fill").font(.system(size: 22, weight: .medium)).foregroundStyle(Color.accentInk)
                .frame(width: 60, height: 60).background(Color.chipFill, in: Circle()).padding(.top, 20)
            HStack(spacing: 7) {
                Circle().fill(Color.attentionInk).frame(width: 7, height: 7)
                Text("Listening").type(17, .medium).foregroundStyle(Color.ink)
            }
            .padding(.top, 14).accessibilityElement(children: .combine).accessibilityLabel("Listening. The microphone is on.")
            GeometryReader { g in
                ScrollView {
                    VStack(spacing: 0) {
                    Text(voice.words.isEmpty ? "Say one task or several. \u{201C}Submit the report at six, call Mum at eight tonight.\u{201D}" : voice.words)
                        .type(voice.words.isEmpty ? 14 : 17).lineSpacing(4).multilineTextAlignment(.center).foregroundStyle(voice.words.isEmpty ? Color.inkMuted : Color.ink)
                        .padding(.horizontal, 28)
                    if !voice.found.isEmpty { found }
                    }
                    .frame(maxWidth: .infinity, minHeight: g.size.height, alignment: .top)
                }
                .defaultScrollAnchor(.bottom).scrollBounceBehavior(.basedOnSize)
            }
            .padding(.top, 18).padding(.bottom, 16)
            bottom {
                if !voice.found.isEmpty { Text("Finishes by itself when you pause").type(12).foregroundStyle(Color.inkMuted).padding(.bottom, 2) }
                Button("Finish") { voice.finish(at: model.clock()) }.buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
                Button("Type instead", action: type).buttonStyle(QuietButton())
            }
        }
    }

    /// What will be saved, growing with the words.
    private var found: some View {
        VStack(spacing: 6) {
            ForEach(Array(voice.found.enumerated()), id: \.offset) { _, d in
                HStack(spacing: 8) {
                    Text(VoiceSession.sentence(d.title)).type(13).foregroundStyle(Color.ink).lineLimit(1)
                    if let s = d.deadline ?? d.start { Text(model.words.due(s, now: model.now, full: true)).type(12, .medium, digits: true).foregroundStyle(Color.accentInk).lineLimit(1).fixedSize() }
                }
                .padding(.horizontal, 11).frame(minHeight: 28).background(Color.quietFill, in: .soft(8))
            }
        }
        .padding(.horizontal, 28).padding(.top, 16)
        .accessibilityElement(children: .combine).accessibilityLabel("\(voice.found.count) task\(voice.found.count == 1 ? "" : "s") so far")
    }

    private var review: some View {
        let n = voice.lines.count
        return VStack(alignment: .leading, spacing: 0) {
            Text("\(n) new task\(n == 1 ? "" : "s")").type(24, .semibold).tracking(-0.3).foregroundStyle(Color.ink).padding(.horizontal, 20).padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
            Text("Click a title or time to change it.").type(13).foregroundStyle(Color.inkMuted).padding(.horizontal, 20).padding(.top, 3).padding(.bottom, 12)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach($voice.lines) { $l in
                        ReviewLine(draft: $l.draft, open: editing == l.id) { editing = editing == l.id ? nil : l.id } remove: {
                            voice.lines.removeAll { $0.id == l.id }
                            if voice.lines.isEmpty { voice.listen() }
                        }
                    }
                }
                .padding(.horizontal, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            bottom {
                Button("Add \(n) task\(n == 1 ? "" : "s")") {
                    if model.add(voice.lines.map(\.draft)) { model.endVoice(); model.path = []; model.tab = .tasks; model.filter = .all; model.completed = false }
                }
                .buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
                Button("Speak again") { voice.lines = []; voice.listen() }.buttonStyle(QuietButton())
            }
        }
    }

    /// Reached from a link. The microphone starts only when a person asks for it here.
    private var ready: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "mic").font(.system(size: 22, weight: .medium)).foregroundStyle(Color.accentInk).frame(width: 60, height: 60).background(Color.chipFill, in: Circle())
            Text("The microphone is off").type(17, .medium).foregroundStyle(Color.ink)
            Spacer()
            bottom {
                Button("Start listening") { voice.begin() }.buttonStyle(PrimaryButton())
                Button("Type instead", action: type).buttonStyle(QuietButton())
            }
        }
    }

    private var consent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer()
            Text("Speech for this language is not on your Mac").type(17, .medium).foregroundStyle(Color.ink)
            Text("If you continue, what you say is sent to Apple to be turned into text. Grove never keeps the audio.").type(14).foregroundStyle(Color.inkMuted)
            Spacer()
            bottom {
                Button("Continue") { model.settings.serverSpeechAllowed = true; voice.listen() }.buttonStyle(PrimaryButton())
                Button("Type instead", action: type).buttonStyle(QuietButton())
            }
            .padding(.horizontal, -20)
        }
        .padding(.horizontal, 20)
    }

    private func failed(_ why: Trouble) -> some View {
        let (title, text): (String, String?) = {
            switch why {
            case .dictation: return ("Dictation is off on this Mac", "Grove uses it to understand speech. Turn it on in Keyboard settings, under Dictation, and add \((Settings.voices.first { $0.0 == model.settings.voice }?.1 ?? "your language").replacingOccurrences(of: ", mixed", with: "")) there.")
            case .refused(let pane): return (pane == "Privacy_Microphone" ? "The microphone is off for Grove" : "Speech recognition is off for Grove", "Allow it in Privacy & Security, then try again.")
            case .other(let s): return (s, nil)
            }
        }()
        return VStack(spacing: 8) {
            Spacer()
            Image(systemName: "mic.slash").type(22).foregroundStyle(Color.inkMuted).padding(.bottom, 4)
            Text(title).type(text == nil ? 14 : 17, text == nil ? .regular : .medium).foregroundStyle(Color.ink).multilineTextAlignment(.center)
            if let text { Text(text).type(13).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
            Spacer()
            bottom {
                if let u = why.settings {
                    Button(why == .dictation ? "Open Keyboard settings" : "Open Privacy settings") { model.stepAside(); NSWorkspace.shared.open(u) }.buttonStyle(PrimaryButton())
                    HStack(spacing: 4) {
                        Button("Try again") { voice.begin() }.buttonStyle(QuietButton())
                        Button("Type instead", action: type).buttonStyle(QuietButton())
                    }
                } else {
                    Button("Type instead", action: type).buttonStyle(PrimaryButton())
                    Button("Try again") { voice.begin() }.buttonStyle(QuietButton())
                }
            }
            .padding(.horizontal, -32)
        }
        .padding(.horizontal, 32)
    }
}

private struct ReviewLine: View {
    @EnvironmentObject var model: AppModel
    @Binding var draft: Draft
    var open: Bool
    var toggle: () -> Void
    var remove: () -> Void

    var body: some View {
        let due = draft.start == nil && draft.deadline != nil
        let stamp = draft.start ?? draft.deadline
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    TextField("Title", text: $draft.title, axis: .vertical).textFieldStyle(.plain).type(14).foregroundStyle(Color.ink).lineLimit(1...3)
                    Button(action: toggle) {
                        HStack(spacing: 4) {
                            Text(label(stamp, due)).type(13, .medium, digits: true).lineLimit(1)
                            Image(systemName: "chevron.down").type(8, .bold).opacity(0.7).rotationEffect(.degrees(open ? 180 : 0))
                        }
                        .foregroundStyle(Color.accentInk).frame(minHeight: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("\(due ? "Deadline" : "Time") for \(draft.title), \(label(stamp, due))").accessibilityHint("Shows the choices")
                }
                IconButton(icon: "xmark", label: "Remove \(draft.title)", size: 10, action: remove).padding(.top, -5)
            }
            .padding(.leading, 8).padding(.top, 9).padding(.bottom, 2)
            if open {
                StampEditor(value: stamp, clear: "Any time") { s in
                    draft.guess = false
                    if due { draft.deadline = s } else { draft.start = s }
                }
            }
        }
        .rowSurface()
    }

    /// A guessed hour carries a question mark until it is looked at.
    private func label(_ s: Stamp?, _ due: Bool) -> String {
        guard let s else { return "Any time" }
        let t = s.day == model.now.day && s.minute != nil ? model.words.time(s.minute!) : model.words.full(s, now: model.now)
        return (due ? "due " + model.inside(t) : t) + (draft.guess ? "?" : "")
    }
}
