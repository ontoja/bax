import AVFoundation
import Observation
import Speech

@Observable
final class Dictation {
    private(set) var listening = false
    private(set) var problem: String?

    @ObservationIgnored private var audio: AVAudioEngine?
    @ObservationIgnored private var feed: SpeechFeed?
    @ObservationIgnored private var run = 0

    static var language: String {
        get { UserDefaults.standard.string(forKey: "dictation").flatMap { $0.isEmpty ? nil : $0 } ?? usual }
        set { UserDefaults.standard.set(newValue, forKey: "dictation") }
    }

    private static var usual: String {
        Locale.preferredLanguages.contains { $0.hasPrefix("pl") } ? "pl-PL" : "en-US"
    }

    static var prompt: String {
        language == "pl-PL" ? "Listening in Polish…" : "Listening in English…"
    }

    func start(_ onText: @escaping (String) -> Void) async {
        cancel()
        problem = nil
        let current = run
        guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
            problem = "Dictation works only in the built app"
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            problem = "Allow the microphone for Bax in System Settings, Privacy & Security"
            return
        }
        do {
            let feed = try await SpeechFeed.open(Locale(identifier: Self.language)) { [weak self] text in
                Task { @MainActor in
                    guard let self, self.run == current else { return }
                    onText(text)
                }
            } onEnd: { [weak self] error in
                Task { @MainActor in
                    guard let self, self.run == current else { return }
                    if let error { self.problem = "Dictation stopped: \(error)" }
                    self.stop()
                }
            }
            guard run == current else { return feed.cancel() }
            let audio = AVAudioEngine()
            let format = audio.inputNode.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                feed.cancel()
                problem = "No microphone found"
                return
            }
            Self.connect(audio, to: feed, format: format)
            audio.prepare()
            do {
                try audio.start()
            } catch {
                feed.cancel()
                throw error
            }
            self.audio = audio
            self.feed = feed
            listening = true
        } catch {
            guard run == current else { return }
            problem = "Dictation did not start: \(error.localizedDescription)"
        }
    }

    func stop() {
        silence()
        feed?.finish()
        feed = nil
    }

    func cancel() {
        run += 1
        silence()
        feed?.cancel()
        feed = nil
    }

    private func silence() {
        listening = false
        audio?.stop()
        audio?.inputNode.removeTap(onBus: 0)
        audio = nil
    }

    nonisolated private static func connect(_ audio: AVAudioEngine, to feed: SpeechFeed, format: AVAudioFormat) {
        audio.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            feed.append(buffer)
        }
    }
}

nonisolated final class SpeechFeed: @unchecked Sendable {
    private let analyzer: SpeechAnalyzer
    private let format: AVAudioFormat
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private var converter: AVAudioConverter?

    private init(analyzer: SpeechAnalyzer, format: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation) {
        self.analyzer = analyzer
        self.format = format
        self.input = input
    }

    static func open(
        _ locale: Locale, onText: @escaping @Sendable (String) -> Void, onEnd: @escaping @Sendable (String?) -> Void
    ) async throws -> SpeechFeed {
        let transcriber = DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
        if let download = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await download.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw CocoaError(.featureUnsupported)
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        Task {
            var done = ""
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    onText(join(done, text))
                    if result.isFinal { done = join(done, text) }
                }
                onEnd(nil)
            } catch is CancellationError {
                onEnd(nil)
            } catch {
                onEnd(error.localizedDescription)
            }
        }
        try await analyzer.start(inputSequence: stream)
        return SpeechFeed(analyzer: analyzer, format: format, input: input)
    }

    static func join(_ before: String, _ next: String) -> String {
        let next = next.trimmingCharacters(in: .whitespaces)
        return before.isEmpty || next.isEmpty ? before + next : "\(before) \(next)"
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.primeMethod = .none
        }
        let size = AVAudioFrameCount((Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up)) + 32
        guard let converter, let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: size) else { return }
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = buffer
        converter.convert(to: output, error: nil) { _, status in
            status.pointee = pending == nil ? .noDataNow : .haveData
            defer { pending = nil }
            return pending
        }
        if output.frameLength > 0 { input.yield(AnalyzerInput(buffer: output)) }
    }

    func finish() {
        input.finish()
        Task { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
    }

    func cancel() {
        input.finish()
        Task { await analyzer.cancelAndFinishNow() }
    }
}
