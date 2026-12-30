import AVFoundation
import NaturalLanguage
import SwiftUI

nonisolated final class Hearing: @unchecked Sendable {
    private let lock = NSLock()
    private var feed: SpeechFeed?
    private var early: [AVAudioPCMBuffer] = []
    private var loud: Float = 0
    private var deaf = false

    var level: Float { lock.withLock { loud } }

    func mute(_ on: Bool) {
        lock.withLock {
            deaf = on
            if on { (loud, early) = (0, []) }
        }
    }

    func use(_ next: SpeechFeed?) {
        let (old, waiting) = lock.withLock {
            let old = feed
            feed = next
            defer { early = [] }
            return (old, next == nil ? [] : early)
        }
        old?.cancel()
        waiting.forEach { next?.append($0) }
    }

    func hear(_ buffer: AVAudioPCMBuffer) {
        guard let mono = Self.mono(buffer), let data = mono.floatChannelData?[0] else { return }
        let count = Int(mono.frameLength)
        var sum: Float = 0
        for at in 0..<count { sum += data[at] * data[at] }
        let power = 20 * log10(max((sum / Float(max(count, 1))).squareRoot(), 0.00001))
        let now = min(max((power + 52) / 40, 0), 1)
        let feed: SpeechFeed? = lock.withLock {
            guard !deaf else { return nil }
            loud = max(now, loud * 0.7)
            if self.feed == nil {
                early.append(mono)
                if early.count > 60 { early.removeFirst() }
            }
            return self.feed
        }
        feed?.append(mono)
    }

    static func mono(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let from = buffer.floatChannelData, let format = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 1),
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength), let to = out.floatChannelData else { return nil }
        out.frameLength = buffer.frameLength
        let step = buffer.stride
        for at in 0..<Int(buffer.frameLength) { to[0][at] = from[0][at * step] }
        return out
    }
}

class VoiceSound {
    static let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    private let audio = AVAudioEngine()
    private let player = AVAudioPlayerNode()

    func start(_ ear: Hearing) throws {
        let input = audio.inputNode
        try? input.setVoiceProcessingEnabled(true)
        input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        audio.attach(player)
        audio.connect(player, to: audio.mainMixerNode, format: Self.format)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw ComputerProblem("No microphone found") }
        Self.listen(input, format, ear)
        audio.prepare()
        try audio.start()
        player.play()
    }

    nonisolated private static func listen(_ input: AVAudioInputNode, _ format: AVAudioFormat, _ ear: Hearing) {
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in ear.hear(buffer) }
    }

    func play(_ buffer: AVAudioPCMBuffer, _ done: @escaping @Sendable () -> Void) {
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in done() }
        if !player.isPlaying { player.play() }
    }

    func hush() { player.stop() }

    func stop() {
        player.stop()
        audio.inputNode.removeTap(onBus: 0)
        audio.stop()
        try? audio.inputNode.setVoiceProcessingEnabled(false)
    }

    nonisolated static func fit(_ parts: [AVAudioPCMBuffer]) -> AVAudioPCMBuffer? {
        guard let format = parts.first?.format, let to = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1),
              let converter = AVAudioConverter(from: format, to: to) else { return nil }
        let frames = parts.reduce(0) { $0 + Double($1.frameLength) }
        guard frames > 0, let out = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(frames * to.sampleRate / format.sampleRate) + 4096) else { return nil }
        nonisolated(unsafe) var rest = parts[...]
        converter.convert(to: out, error: nil) { _, status in
            guard let next = rest.popFirst() else {
                status.pointee = .endOfStream
                return nil
            }
            status.pointee = .haveData
            return next
        }
        return out.frameLength > 0 ? out : nil
    }
}

enum Reading {
    static let voices = ["marin", "cedar", "alloy", "ash", "ballad", "coral", "echo", "sage", "shimmer", "verse"]

    static var online: Bool {
        get { UserDefaults.standard.bool(forKey: "onlineVoice") }
        set { UserDefaults.standard.set(newValue, forKey: "onlineVoice") }
    }

    static var onlineVoice: String {
        get { UserDefaults.standard.string(forKey: "onlineVoiceName") ?? "marin" }
        set { UserDefaults.standard.set(newValue, forKey: "onlineVoiceName") }
    }

    static func chosen(_ language: String) -> String { UserDefaults.standard.string(forKey: "voice-\(language)") ?? "" }
    static func choose(_ id: String, _ language: String) { UserDefaults.standard.set(id, forKey: "voice-\(language)") }

    static func list(_ language: String) -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(language) && !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.identifier.contains("eloquence") }
            .sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }
    }

    static func voice(_ language: String) -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice(identifier: chosen(language)) ?? list(language).first { $0.quality != .default }
            ?? AVSpeechSynthesisVoice(language: language == "pl" ? "pl-PL" : "en-US")
    }

    static func language(_ text: String) -> String {
        let usual = String(Dictation.language.prefix(2))
        let finder = NLLanguageRecognizer()
        finder.languageConstraints = [.polish, .english]
        finder.languageHints = [.polish: usual == "pl" ? 0.55 : 0.45, .english: usual == "pl" ? 0.45 : 0.55]
        finder.processString(text)
        return finder.dominantLanguage?.rawValue ?? usual
    }

    static func sentences(_ text: String, from start: Int, all: Bool) -> (found: [String], end: Int) {
        var (found, at, end) = ([String](), start, start)
        let letters = Array(text)
        var fence = letters.prefix(start).split(separator: "\n", omittingEmptySubsequences: false).filter { String($0).trimmingCharacters(in: .whitespaces).hasPrefix("```") }.count % 2 == 1
        var line = start
        func keep(_ to: Int) {
            let clean = plain(String(letters[end..<to]))
            if !fence, !clean.isEmpty { found.append(clean) }
            end = to
        }
        while at < letters.count {
            let letter = letters[at]
            if letter == "\n" {
                let whole = String(letters[line..<at]).trimmingCharacters(in: .whitespaces)
                if whole.hasPrefix("```") {
                    end = at + 1
                    fence.toggle()
                } else {
                    keep(at + 1)
                }
                line = at + 1
            } else if !fence, ".!?…".contains(letter), at + 1 < letters.count, letters[at + 1] == " ", at - end > 12 {
                keep(at + 1)
            }
            at += 1
        }
        if all, end < letters.count {
            if String(letters[line...]).trimmingCharacters(in: .whitespaces).hasPrefix("```") { end = letters.count } else { keep(letters.count) }
        }
        return (found, end)
    }

    static func plain(_ text: String) -> String {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("|") || line.wholeMatch(of: #/[-*_=\s]+/#) != nil { return "" }
        let bare = line.replacing(#/^(#{1,6}|[-*+>]|\d+\.)\s+/#, with: "")
        let shown = (try? AttributedString(markdown: bare)).map { String($0.characters) } ?? bare
        return shown.replacing(#/https?:\/\/\S+/#, with: "").replacing("`", with: "").trimmingCharacters(in: .whitespaces)
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func echoes(_ heard: String, _ said: String) -> Bool {
        let (mine, own) = (words(heard), Set(words(said)))
        guard !mine.isEmpty else { return true }
        return Double(mine.count { own.contains($0) }) / Double(mine.count) >= 0.6
    }

    static func stops(_ text: String) -> Bool {
        ["stop", "stój", "przestań", "cisza", "wystarczy", "be quiet", "shut up", "zatrzymaj się"].contains(words(text).joined(separator: " "))
    }
}

@Observable
final class Voice {
    enum State { case off, starting, listening, thinking, speaking }

    private(set) var state = State.off
    private(set) var talk: Conversation?
    private(set) var heard = ""
    private(set) var saying = ""
    private(set) var level: Float = 0
    var muted = false { didSet { ear.mute(muted) } }
    @ObservationIgnored weak var store: Store?
    @ObservationIgnored let ear = Hearing()
    @ObservationIgnored private let makeSound: () -> VoiceSound
    @ObservationIgnored private var sound: VoiceSound?
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var pause: Task<Void, Never>?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var speech: Task<Void, Never>?
    @ObservationIgnored private var queue: [String] = []
    @ObservationIgnored private var recent: [String] = []
    @ObservationIgnored private var playing = 0
    @ObservationIgnored private var read: [UUID: Int] = [:]
    @ObservationIgnored private var from = 0
    @ObservationIgnored private var asked: Int?
    @ObservationIgnored private var offline = false
    @ObservationIgnored private let mouth = Mouth()

    static let manner = """
    The user talks to you by voice and hears your answer read aloud. Answer in the language they speak, in one to three short, natural sentences. \
    No lists, headings, tables, code or links in the answer unless they ask to see them. If you did something bigger, say the result in a sentence.
    """

    init(_ sound: @escaping () -> VoiceSound = VoiceSound.init) { makeSound = sound }

    func toggle(_ talk: Conversation) {
        if self.talk === talk { end() } else { Task { await start(talk) } }
    }

    func start(_ talk: Conversation) async {
        end()
        guard talk.model != nil else {
            store?.go(.settings)
            store?.tell("Connect a model first")
            return
        }
        guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else { return tell("Voice works only in the built app") }
        self.talk = talk
        state = .starting
        let current = run
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            if run == current { end() }
            return tell("Allow the microphone for Bax in System Settings, Privacy & Security")
        }
        guard run == current else { return }
        await begin(talk)
    }

    func begin(_ talk: Conversation) async {
        self.talk = talk
        let current = run
        from = talk.items.count
        read = [:]
        offline = !Reading.online
        do {
            let sound = makeSound()
            try sound.start(ear)
            self.sound = sound
            try await listen()
            guard run == current else { return }
            state = .listening
            loop = Task { [weak self] in
                while !Task.isCancelled {
                    self?.follow()
                    try? await Task.sleep(for: .milliseconds(90))
                }
            }
        } catch {
            guard run == current else { return }
            end()
            tell("Voice did not start: \(error.localizedDescription)")
        }
    }

    func end() {
        run += 1
        turn += 1
        [pause, loop, speech].forEach { $0?.cancel() }
        (pause, loop, speech) = (nil, nil, nil)
        ear.use(nil)
        sound?.stop()
        sound = nil
        (queue, recent, playing) = ([], [], 0)
        (heard, saying, level) = ("", "", 0)
        asked = nil
        if muted { muted = false }
        talk = nil
        state = .off
    }

    private func tell(_ text: String) { store?.tell(text) }

    private func listen() async throws {
        turn += 1
        let current = turn
        ear.use(nil)
        let feed = try await SpeechFeed.open(Locale(identifier: Dictation.language)) { [weak self] text in
            Task { @MainActor in
                guard let self, self.turn == current else { return }
                self.hear(text)
            }
        } onEnd: { [weak self] error in
            Task { @MainActor in
                guard let self, let error, self.turn == current, self.talk != nil else { return }
                self.end()
                self.tell("Voice stopped: \(error)")
            }
        }
        guard turn == current else { return feed.cancel() }
        ear.use(feed)
    }

    private func again() {
        heard = ""
        Task {
            do { try await listen() } catch {
                end()
                tell("Voice stopped: \(error.localizedDescription)")
            }
        }
    }

    func hear(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard talk != nil, text != heard, text.contains(where: \.isLetter) else { return }
        if state == .speaking {
            guard Reading.words(text).count >= 2 || Reading.stops(text), !Reading.echoes(text, recent.joined(separator: " ")) else { return }
            interrupt()
        }
        heard = text
        pause?.cancel()
        pause = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1300))
            if !Task.isCancelled { self?.send() }
        }
    }

    private func send() {
        guard let talk, let store, !heard.isEmpty else { return }
        let text = heard
        again()
        if Reading.stops(text) {
            if talk.running { store.stop(talk) }
            return
        }
        skip()
        if store.post(Outgoing(text: text, context: Self.manner), to: talk) { state = .thinking } else { end() }
    }

    func interrupt() {
        speech?.cancel()
        speech = nil
        queue = []
        playing = 0
        saying = ""
        sound?.hush()
        skip()
        state = talk?.running == true ? .thinking : .listening
    }

    private func skip() {
        guard let talk else { return }
        for item in talk.items where item.kind == .text { read[item.id] = item.text.count }
    }

    private func follow() {
        guard let talk else { return }
        let now = ear.level
        if abs(now - level) > 0.02 { level = now }
        for (at, item) in talk.items.enumerated() where at >= from && item.kind == .text {
            let done = !talk.running || at < talk.items.count - 1 || !talk.textOpen
            let start = read[item.id] ?? 0
            guard item.text.count > start else { continue }
            let part = Reading.sentences(item.text, from: start, all: done)
            read[item.id] = part.end
            queue += part.found
        }
        if let question = talk.questions.first, question.id != asked {
            asked = question.id
            queue.append(Dictation.language.hasPrefix("pl") ? "Potrzebuję twojej zgody na ekranie." : "I need your OK on the screen.")
        }
        if speech == nil, !queue.isEmpty { speak() }
        if state == .thinking || state == .speaking, playing == 0, speech == nil, queue.isEmpty {
            let next: State = talk.running ? .thinking : .listening
            if state == .speaking {
                saying = ""
                if heard.isEmpty || Reading.echoes(heard, recent.joined(separator: " ")) { again() }
            }
            if state != next { state = next }
        }
    }

    private func speak() {
        let current = run
        speech = Task { [weak self] in
            while let self, self.run == current, !Task.isCancelled, !self.queue.isEmpty {
                let text = self.offline ? self.queue.removeFirst() : self.queue.joined(separator: " ")
                if !self.offline { self.queue = [] }
                let buffer = await self.record(text)
                guard self.run == current, !Task.isCancelled else { return }
                guard let buffer else { continue }
                self.recent = (self.recent + [text]).suffix(6)
                if self.playing == 0 { self.saying = text }
                self.playing += 1
                self.state = .speaking
                self.sound?.play(buffer) { [weak self] in
                    Task { @MainActor in
                        guard let self, self.run == current else { return }
                        self.playing = max(self.playing - 1, 0)
                        if self.playing > 0 { self.saying = text }
                    }
                }
                while self.playing > 2, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(80)) }
            }
            if let self, self.run == current, !Task.isCancelled { self.speech = nil }
        }
    }

    private func record(_ text: String) async -> AVAudioPCMBuffer? {
        if !offline, let store {
            do {
                let path: String = try await store.engine.call("speak", ["text": text, "voice": Reading.onlineVoice])
                let url = URL(fileURLWithPath: path)
                defer { try? FileManager.default.removeItem(at: url) }
                let file = try AVAudioFile(forReading: url)
                guard let whole = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { return nil }
                try file.read(into: whole)
                return VoiceSound.fit([whole])
            } catch {
                guard !Task.isCancelled else { return nil }
                offline = true
                tell("\(error.localizedDescription). A macOS voice reads on")
            }
        }
        return await say(text)
    }

    func say(_ text: String) async -> AVAudioPCMBuffer? {
        let words = AVSpeechUtterance(string: text)
        words.voice = Reading.voice(Reading.language(text))
        return VoiceSound.fit(await mouth.read(words))
    }
}

nonisolated final class Mouth: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let synth = AVSpeechSynthesizer()
    private let lock = NSLock()
    private var parts: [AVAudioPCMBuffer] = []
    private var done: CheckedContinuation<[AVAudioPCMBuffer], Never>?

    override init() {
        super.init()
        synth.delegate = self
    }

    func read(_ words: AVSpeechUtterance) async -> [AVAudioPCMBuffer] {
        close()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { next in
                lock.withLock { (parts, done) = ([], next) }
                synth.write(words) { [weak self] buffer in
                    guard let self, let part = buffer as? AVAudioPCMBuffer else { return }
                    if part.frameLength > 0 { lock.withLock { self.parts.append(part) } } else { close() }
                }
            }
        } onCancel: {
            synth.stopSpeaking(at: .immediate)
            close()
        }
    }

    private func close() {
        let (next, all) = lock.withLock {
            defer { (done, parts) = (nil, []) }
            return (done, parts)
        }
        next?.resume(returning: all)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { close() }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { close() }
}

struct VoiceBar: View {
    @Environment(Store.self) private var store
    let talk: Conversation

    var body: some View {
        let voice = store.voice
        HStack(spacing: 18) {
            Button { voice.interrupt() } label: {
                Ghost(pixel: 3, mood: mood(voice.state)).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(voice.state != .speaking)
            .help(voice.state == .speaking ? "Stop reading, Space" : "")
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel("Stop reading")
            VStack(alignment: .leading, spacing: 5) {
                Text(title(voice)).font(Theme.small).foregroundStyle(voice.state == .listening ? Theme.accent : Theme.muted)
                Text(caption(voice))
                    .font(.system(size: 16))
                    .foregroundStyle(voice.state == .listening && voice.heard.isEmpty ? Theme.faint : Theme.text)
                    .lineLimit(3)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
            }
            LevelBars(level: voice.muted ? 0 : voice.level, lit: voice.state == .listening)
            HStack(spacing: 6) {
                IconButton(symbol: voice.muted ? "mic.slash.fill" : "mic", help: voice.muted ? "Turn the microphone on" : "Mute the microphone", size: 15, active: voice.muted) {
                    voice.muted.toggle()
                }
                Button("End") { voice.end() }
                    .buttonStyle(PillButton(prominent: true))
                    .keyboardShortcut(.cancelAction)
                    .help("End the voice conversation, Esc")
            }
        }
        .padding(.leading, 22)
        .padding(.trailing, 14)
        .padding(.top, 22)
        .padding(.bottom, 14)
        .background(Theme.raised, in: .rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(voice.state == .listening ? Theme.accent.opacity(0.6) : Theme.border) }
    }

    private func mood(_ state: Voice.State) -> Ghost.Mood {
        if !talk.questions.isEmpty { return .waiting }
        return switch state {
        case .off, .starting: .idle
        case .listening: .listening
        case .thinking: .working
        case .speaking: .speaking
        }
    }

    private func title(_ voice: Voice) -> String {
        if voice.muted { return "The microphone is off" }
        if !talk.questions.isEmpty { return "Needs your OK above" }
        return switch voice.state {
        case .off, .starting: "Getting ready…"
        case .listening: Dictation.prompt
        case .thinking: talk.running ? talk.status : "Thinking"
        case .speaking: "Speaking. Just start talking to interrupt"
        }
    }

    private func caption(_ voice: Voice) -> String {
        if !voice.heard.isEmpty { return voice.heard }
        return switch voice.state {
        case .listening: "Say something"
        case .speaking: voice.saying
        default: ""
        }
    }
}

struct LevelBars: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let level: Float
    let lit: Bool
    private static let shape: [CGFloat] = [0.45, 0.8, 1, 0.7, 0.4]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Self.shape.indices, id: \.self) { at in
                Capsule()
                    .fill(lit ? Theme.accent : Theme.faint)
                    .frame(width: 4, height: 5 + CGFloat(still ? 0.2 : level) * 30 * Self.shape[at])
            }
        }
        .frame(width: 36, height: 40)
        .animation(.easeOut(duration: 0.12), value: level)
        .accessibilityHidden(true)
    }
}

struct VoiceSettings: View {
    @Environment(Store.self) private var store
    @State private var online = Reading.online
    @State private var onlineVoice = Reading.onlineVoice
    @State private var picked = ["pl": Reading.chosen("pl"), "en": Reading.chosen("en")]

    var body: some View {
        let ready = store.providers.first { $0.name == "openai" }?.ready == true
        SettingsGroup(
            title: "Voice conversations",
            note: online ? "OpenAI bills your key for every sentence. Your speech is still recognized on this Mac, and only the text of the answer is sent."
                : "Free and offline. Better voices download in System Settings, Accessibility, Read & Speak."
        ) {
            SettingsRow(title: "Who reads the answers") {
                Picker("Who reads the answers", selection: $online) {
                    Text("macOS voice").tag(false)
                    Text("OpenAI, paid").tag(true)
                }
                .labelsHidden()
                .fixedSize()
                .onChange(of: online) { Reading.online = online }
            }
            if online {
                if !ready {
                    SettingsRow(title: "OpenAI needs an API key", detail: "Until then a macOS voice reads") {
                        Button("Add key") { store.settingsTab = .models }.buttonStyle(PillButton(prominent: true))
                    }
                }
                SettingsRow(title: "OpenAI voice") {
                    Picker("OpenAI voice", selection: $onlineVoice) {
                        ForEach(Reading.voices, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: onlineVoice) { Reading.onlineVoice = onlineVoice }
                }
            } else {
                row("Polish voice", "pl")
                row("English voice", "en")
            }
        }
    }

    private func row(_ title: String, _ language: String) -> some View {
        SettingsRow(title: title) {
            Picker(title, selection: Binding(get: { picked[language] ?? "" }, set: { value in
                picked[language] = value
                Reading.choose(value, language)
            })) {
                Text("Best on this Mac").tag("")
                ForEach(Reading.list(language), id: \.identifier) { voice in
                    Text(voice.quality == .premium ? "\(voice.name), premium" : voice.quality == .enhanced ? "\(voice.name), enhanced" : voice.name).tag(voice.identifier)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}
