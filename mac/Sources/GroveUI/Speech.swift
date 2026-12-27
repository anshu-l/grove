import AVFoundation
import GroveCore
import Speech
import SwiftUI

/// Where words come from. Apple's recogniser in the app, a script in captures.
@MainActor
protocol SpeechSource: AnyObject {
    /// True if speech never leaves this Mac.
    var onDevice: Bool { get }
    var available: Bool { get }
    func start(words: @escaping (String) -> Void, failed: @escaping (Trouble) -> Void)
    func stop()
}

/// Why listening did not work, and what a person can do about it.
enum Trouble: Error, Equatable {
    /// macOS Dictation is off, or the language is missing from it. Speech recognition does not work without it.
    case dictation
    /// The place in System Settings, Privacy & Security, where Grove was refused.
    case refused(String)
    case other(String)

    /// What Apple's recogniser reports when Dictation is off, blocked, or lacks the language.
    static func isDictation(_ e: NSError) -> Bool {
        (e.domain == "kAFAssistantErrorDomain" && [102, 201, 1100, 1101].contains(e.code)) || (e.domain == "kLSRErrorDomain" && [102, 201].contains(e.code))
    }
    var settings: URL? {
        switch self {
        case .dictation: return URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Dictation")
        case .refused(let pane): return URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(pane)")
        case .other: return nil
        }
    }
}

/// One value handed between the main thread and the audio thread.
final class Shared<T: AnyObject>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T?
    func set(_ v: T?) { lock.withLock { value = v } }
    /// The value cannot be swapped out while it is being used.
    func with(_ use: (T) -> Void) { lock.withLock { if let value { use(value) } } }
}

@MainActor
final class AppleSpeech: SpeechSource {
    private let locale: Locale
    private var recogniser: SFSpeechRecognizer?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var before = ""
    private var running = false, tapped = false
    private var quickFailures = 0
    private var visit = 0
    private let feed = Shared<SFSpeechAudioBufferRecognitionRequest>()

    init(locale: String) { self.locale = Locale(identifier: locale); recogniser = SFSpeechRecognizer(locale: self.locale) }
    var onDevice: Bool { recogniser?.supportsOnDeviceRecognition ?? false }
    var available: Bool { recogniser != nil }
    /// macOS has not had its answers yet, so its questions are what is in front.
    static var asking: Bool { SFSpeechRecognizer.authorizationStatus() == .notDetermined || AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined }

    func start(words: @escaping (String) -> Void, failed: @escaping (Trouble) -> Void) {
        visit += 1
        let mine = visit
        SFSpeechRecognizer.requestAuthorization { s in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard mine == self.visit else { return } // cancelled while macOS was asking
                guard s == .authorized else { return failed(.refused("Privacy_SpeechRecognition")) }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    DispatchQueue.main.async { MainActor.assumeIsolated {
                        guard mine == self.visit else { return }
                        guard ok else { return failed(.refused("Privacy_Microphone")) }
                        self.listen(words, failed)
                    } }
                }
            } }
        }
    }

    private func listen(_ words: @escaping (String) -> Void, _ failed: @escaping (Trouble) -> Void) {
        // A new one each time: the old one does not notice that Dictation was switched on.
        recogniser = SFSpeechRecognizer(locale: locale)
        guard let recogniser, recogniser.isAvailable else { return failed(onDevice ? .dictation : .other("Speech recognition needs the internet for this language, and it cannot be reached right now.")) }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return failed(.other("No microphone was found.")) }
        running = true
        before = ""
        quickFailures = 0
        segment(words, failed)
        tapped = true
        // Audio goes straight to the recogniser and is never kept.
        let feed = feed
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { b, _ in feed.with { $0.append(b) } }
        engine.prepare()
        do { try engine.start() } catch { stop(); failed(.other("The microphone could not start.")) }
    }


    /// The recogniser ends a request after a pause; a new one carries on so several tasks fit in one go.
    private func segment(_ words: @escaping (String) -> Void, _ failed: @escaping (Trouble) -> Void) {
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true
        r.requiresOnDeviceRecognition = onDevice
        r.addsPunctuation = true
        request = r
        feed.set(r)
        let began = Date()
        task = recogniser?.recognitionTask(with: r) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let ended = result?.isFinal == true || error != nil
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, self.running, self.request === r else { return }
                if let text, !text.isEmpty { words([self.before, text].filter { !$0.isEmpty }.joined(separator: ". ")) }
                if let e = error as NSError?, Trouble.isDictation(e) { return failed(.dictation) }
                if ended {
                    // Silence ends a request too; only failing at once, again and again, means it is broken.
                    self.quickFailures = error != nil && Date().timeIntervalSince(began) < 0.5 ? self.quickFailures + 1 : 0
                    if self.quickFailures > 3 { return failed(.other("Speech recognition stopped working. Try again in a moment.")) }
                    if let text, !text.isEmpty { self.before = [self.before, text].filter { !$0.isEmpty }.joined(separator: ". ") }
                    self.segment(words, failed)
                }
            } }
        }
    }

    func stop() {
        visit += 1
        running = false
        feed.set(nil)
        // Touching the input before permission would bring up the microphone question.
        if tapped {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            tapped = false
        }
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
    }
}

/// One spoken visit: ask if needed, listen, review, then save everything together or nothing.
@MainActor
final class VoiceSession: ObservableObject {
    enum Stage: Equatable { case ready, consent, listening, review, failed(Trouble) }
    struct Line: Identifiable, Equatable { let id = UUID(); var draft: Draft }

    @Published var stage = Stage.listening
    @Published var words = ""
    /// What the words so far would become.
    @Published private(set) var found: [Draft] = []
    @Published var lines: [Line] = []
    private let source: SpeechSource
    private let allowed: Bool
    private let clock: () -> Date
    private var quiet: Task<Void, Never>?
    /// Seconds without a new word after which it finishes by itself.
    var pause = 3.0

    init(settings: Settings, source: SpeechSource, clock: @escaping () -> Date) { self.source = source; allowed = settings.serverSpeechAllowed; self.clock = clock }

    func begin() {
        guard source.available else { stage = .failed(.other("Speech recognition does not support this language on your Mac.")); return }
        if !source.onDevice, !allowed { stage = .consent } else { listen() }
    }

    func listen() {
        words = ""
        found = []
        stage = .listening
        source.start(words: { [weak self] in self?.heard($0) }, failed: { [weak self] in self?.broke($0) })
    }

    /// What was already heard is not lost with the rest.
    private func broke(_ why: Trouble) {
        guard found.isEmpty else { return finish(at: clock()) }
        quiet?.cancel()
        source.stop()
        stage = .failed(why)
    }

    private func heard(_ text: String) {
        guard stage == .listening, text != words else { return }
        words = text
        found = Understand.all(text, at: clock())
        quiet?.cancel()
        guard !found.isEmpty else { return }
        quiet = Task { [weak self, pause] in
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled, let self, self.stage == .listening else { return }
            self.finish(at: self.clock())
        }
    }

    func finish(at now: Date) {
        quiet?.cancel()
        source.stop()
        lines += Understand.all(words, at: now).map { d in
            var d = d
            d.title = VoiceSession.sentence(d.title)
            return Line(draft: d)
        }
        stage = lines.isEmpty ? .failed(.other("Nothing was heard. Try again, or type instead.")) : .review
    }
    /// Speech often comes in lower case.
    static func sentence(_ t: String) -> String { t.prefix(1).uppercased() + t.dropFirst() }

    func stop() { quiet?.cancel(); source.stop() }
}
