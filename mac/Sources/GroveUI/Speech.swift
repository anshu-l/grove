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
    func start(words: @escaping (String) -> Void, failed: @escaping (String) -> Void)
    func stop()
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
    private let recogniser: SFSpeechRecognizer?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var before = ""
    private var running = false, tapped = false
    private var quickFailures = 0
    private let feed = Shared<SFSpeechAudioBufferRecognitionRequest>()

    init(locale: String) { recogniser = SFSpeechRecognizer(locale: Locale(identifier: locale)) }
    var onDevice: Bool { recogniser?.supportsOnDeviceRecognition ?? false }
    var available: Bool { recogniser != nil }

    func start(words: @escaping (String) -> Void, failed: @escaping (String) -> Void) {
        SFSpeechRecognizer.requestAuthorization { s in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard s == .authorized else { return failed("Speech recognition is off for Grove. You can allow it in System Settings, Privacy & Security.") }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    DispatchQueue.main.async { MainActor.assumeIsolated {
                        guard ok else { return failed("The microphone is off for Grove. You can allow it in System Settings, Privacy & Security.") }
                        self.listen(words, failed)
                    } }
                }
            } }
        }
    }

    private func listen(_ words: @escaping (String) -> Void, _ failed: @escaping (String) -> Void) {
        guard let recogniser, recogniser.isAvailable else { return failed("Speech recognition is not available right now.") }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return failed("No microphone was found.") }
        running = true
        before = ""
        quickFailures = 0
        segment(words, failed)
        tapped = true
        // Audio goes straight to the recogniser and is never kept.
        let feed = feed
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { b, _ in feed.with { $0.append(b) } }
        engine.prepare()
        do { try engine.start() } catch { stop(); failed("The microphone could not start.") }
    }


    /// The recogniser ends a request after a pause; a new one carries on so several tasks fit in one go.
    private func segment(_ words: @escaping (String) -> Void, _ failed: @escaping (String) -> Void) {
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
                if ended {
                    // Silence ends a request too; only failing at once, again and again, means it is broken.
                    self.quickFailures = error != nil && Date().timeIntervalSince(began) < 0.5 ? self.quickFailures + 1 : 0
                    if self.quickFailures > 3 { return failed("Speech recognition stopped working. Try again in a moment.") }
                    if let text, !text.isEmpty { self.before = [self.before, text].filter { !$0.isEmpty }.joined(separator: ". ") }
                    self.segment(words, failed)
                }
            } }
        }
    }

    func stop() {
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
    enum Stage: Equatable { case ready, consent, listening, review, failed(String) }
    struct Line: Identifiable, Equatable { let id = UUID(); var draft: Draft }

    @Published var stage = Stage.listening
    @Published var words = ""
    @Published var lines: [Line] = []
    private let source: SpeechSource
    private let allowed: Bool

    init(settings: Settings, source: SpeechSource) { self.source = source; allowed = settings.serverSpeechAllowed }

    func begin() {
        guard source.available else { stage = .failed("Speech recognition does not support this language on your Mac."); return }
        if !source.onDevice, !allowed { stage = .consent } else { listen() }
    }

    func listen() {
        words = ""
        stage = .listening
        source.start(words: { [weak self] in self?.words = $0 }, failed: { [weak self] in self?.source.stop(); self?.stage = .failed($0) })
    }

    func finish(at now: Date) {
        source.stop()
        lines += Understand.all(words, at: now).map { d in
            var d = d
            d.title = d.title.prefix(1).uppercased() + d.title.dropFirst() // speech often comes in lower case
            return Line(draft: d)
        }
        stage = lines.isEmpty ? .failed("Nothing was heard. Try again, or type instead.") : .review
    }

    func stop() { source.stop() }
}
