import Foundation

nonisolated struct EngineError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

nonisolated private struct Head: Decodable {
    let id: Int?
    let event: String?
    let error: String?
}

nonisolated private struct Envelope<T: Decodable>: Decodable {
    let result: T
}

nonisolated struct Nothing: Decodable {
    init(from decoder: Decoder) throws {}
}

nonisolated enum Incoming: Sendable {
    case event(Event)
    case answer(id: Int, data: Data, error: String?)
    case closed
}

final class Engine {
    var onEvent: (Event) -> Void = { _ in }
    var onClose: () -> Void = {}
    var environment: @Sendable () -> [String: String] = { ShellEnvironment.load() }

    private var process: Process?
    private var input: FileHandle?
    private var waiting: [Int: CheckedContinuation<Data, Error>] = [:]
    private var next = 0

    static var binary: URL {
        if let path = ProcessInfo.processInfo.environment["BAX_ENGINE"] {
            return URL(fileURLWithPath: path)
        }
        return Bundle.main.bundleURL.appending(path: "Contents/Helpers/bax")
    }

    func start() async throws {
        let environment = await Task.detached(operation: environment).value
        let process = Process()
        process.executableURL = Self.binary
        process.arguments = ["serve"]
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        let stdin = Pipe()
        let stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw EngineError(message: "The bax engine did not start: \(error.localizedDescription)")
        }
        self.process = process
        input = stdin.fileHandleForWriting
        let stream = Self.read(stdout.fileHandleForReading)
        Task { [weak self] in
            for await message in stream {
                self?.receive(message)
            }
        }
    }

    func stop() {
        try? input?.close()
        input = nil
    }

    func call<T: Decodable & Sendable>(_ method: String, _ params: [String: Any] = [:]) async throws -> T {
        guard let input else { throw EngineError(message: "The bax engine is not running") }
        next += 1
        let id = next
        var data = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
        data.append(0x0A)
        let answer = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            waiting[id] = continuation
            do {
                try input.write(contentsOf: data)
            } catch {
                waiting[id] = nil
                continuation.resume(throwing: EngineError(message: "The bax engine stopped"))
            }
        }
        return try await Task.detached {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            return try decoder.decode(Envelope<T>.self, from: answer).result
        }.value
    }

    func run(_ method: String, _ params: [String: Any] = [:]) async throws {
        let _: Nothing? = try await call(method, params)
    }

    private func receive(_ message: Incoming) {
        switch message {
        case .event(let event):
            onEvent(event)
        case .answer(let id, let data, let error):
            guard let continuation = waiting.removeValue(forKey: id) else { return }
            if let error {
                continuation.resume(throwing: EngineError(message: error))
            } else {
                continuation.resume(returning: data)
            }
        case .closed:
            input = nil
            process = nil
            let open = waiting.values
            waiting.removeAll()
            open.forEach { $0.resume(throwing: EngineError(message: "The bax engine stopped")) }
            onClose()
        }
    }

    nonisolated private static func read(_ handle: FileHandle) -> AsyncStream<Incoming> {
        AsyncStream(bufferingPolicy: .unbounded) { continuation in
            let thread = Thread {
                let decoder = JSONDecoder()
                decoder.keyDecodingStrategy = .convertFromSnakeCase
                var buffer = Data()
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let end = buffer.firstIndex(of: 0x0A) {
                        let line = Data(buffer[buffer.startIndex..<end])
                        buffer.removeSubrange(buffer.startIndex...end)
                        guard let head = try? decoder.decode(Head.self, from: line) else { continue }
                        if head.event != nil {
                            if let event = try? decoder.decode(Event.self, from: line) {
                                continuation.yield(.event(event))
                            }
                        } else if let id = head.id {
                            continuation.yield(.answer(id: id, data: line, error: head.error))
                        }
                    }
                }
                continuation.yield(.closed)
                continuation.finish()
            }
            thread.name = "bax engine reader"
            thread.start()
        }
    }
}

nonisolated enum ShellEnvironment {
    static func load() -> [String: String] {
        var result = ProcessInfo.processInfo.environment
        let kept = result.filter { $0.key.hasPrefix("BAX_") }
        let shell = result["SHELL"] ?? "/bin/zsh"
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-ilc", "printf 'BAX\\0ENV\\0'; /usr/bin/env -0"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return withDefaults(result) }
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + 5)
        timer.setEventHandler { process.terminate() }
        timer.resume()
        let data = (try? output.fileHandleForReading.readToEnd()) ?? Data()
        timer.cancel()
        let parts = String(decoding: data, as: UTF8.self).components(separatedBy: "\0")
        if let start = parts.firstIndex(of: "ENV") {
            for part in parts[(start + 1)...] {
                guard let split = part.firstIndex(of: "=") else { continue }
                result[String(part[..<split])] = String(part[part.index(after: split)...])
            }
        }
        result.merge(kept) { _, kept in kept }
        result["PWD"] = nil
        return withDefaults(result)
    }

    private static func withDefaults(_ environment: [String: String]) -> [String: String] {
        var result = environment
        let home = NSHomeDirectory()
        var path = (result["PATH"] ?? "").split(separator: ":").map(String.init)
        for extra in ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        where !path.contains(extra) {
            path.append(extra)
        }
        result["PATH"] = path.joined(separator: ":")
        return result
    }
}
