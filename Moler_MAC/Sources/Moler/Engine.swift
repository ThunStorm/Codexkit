import Darwin
import Foundation

enum EngineError: LocalizedError {
    case missing
    case invalidReply
    case failed(Int32)

    var errorDescription: String? {
        switch self {
        case .missing: "找不到应用内的 Mole 引擎。"
        case .invalidReply: "Mole 返回的数据无法读取。"
        case .failed(let code): "Mole 任务未完成（退出码 \(code)）。"
        }
    }
}

enum Engine {
    static let version = "1.76.0"
    static let directory = Bundle.main.resourceURL?.appending(path: "Engine", directoryHint: .isDirectory)

    static func process(_ executable: String, arguments: [String] = []) throws -> Process {
        guard let url = directory?.appending(path: executable),
              FileManager.default.isExecutableFile(atPath: url.path)
        else { throw EngineError.missing }

        let process = Process()
        process.executableURL = url
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "USER": NSUserName(),
            "TMPDIR": FileManager.default.temporaryDirectory.path,
            "LANG": "en_US.UTF-8"
        ]
        process.standardError = FileHandle.nullDevice
        return process
    }

    static func read<T: Decodable & Sendable>(_ type: T.Type, _ arguments: [String]) async throws -> T {
        try await Task.detached(priority: .utility) {
            let process = try process("mole", arguments: arguments)
            let output = Pipe()
            process.standardOutput = output
            process.standardInput = FileHandle.nullDevice
            try process.run()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 45) {
                if process.isRunning { process.terminate() }
            }

            var body = Data()
            while let chunk = try output.fileHandleForReading.read(upToCount: 32_768), !chunk.isEmpty {
                guard body.count + chunk.count < 16_777_216 else {
                    process.terminate()
                    throw EngineError.invalidReply
                }
                body.append(chunk)
            }
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw EngineError.failed(process.terminationStatus) }
            return try JSONDecoder().decode(type, from: body)
        }.value
    }
}

struct Candidate: Decodable, Identifiable, Sendable {
    enum Category: String, Decodable, CaseIterable, Sendable {
        case diagnostic, rotatedLog, appLog

        var label: String {
            switch self {
            case .diagnostic: "诊断报告"
            case .rotatedLog: "轮转日志"
            case .appLog: "App 旧日志"
            }
        }
    }

    let id: Int
    let path: String
    let size: Int64
    let category: Category
    var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

enum ItemStatus: String, Decodable, Sendable {
    case trashed, kept, failed, cancelled, busy, unknown

    var label: String {
        switch self {
        case .trashed: "已移入废纸篓"
        case .kept: "状态变化或受保护，已保留"
        case .failed: "移动失败，请在原位置和废纸篓核对"
        case .cancelled: "已取消，未处理"
        case .busy: "另一批次正在执行，未处理"
        case .unknown: "结果待核对"
        }
    }
}

struct CleanEvent: Decodable, Sendable {
    enum Kind: String, Decodable { case preview, result, finished }
    let kind: Kind
    let items: [Candidate]?
    let partial: Bool?
    let id: Int?
    let status: ItemStatus?
}

@MainActor
final class CleanSession {
    let events: AsyncThrowingStream<CleanEvent, Error>
    private let process: Process
    private let input: FileHandle
    private var sent = false

    init() throws {
        let child = try Engine.process("bin/selective.sh")
        let inputPipe = Pipe()
        let output = Pipe()
        child.standardInput = inputPipe
        child.standardOutput = output
        try child.run()
        process = child
        input = inputPipe.fileHandleForWriting

        let (stream, sink) = AsyncThrowingStream<CleanEvent, Error>.makeStream()
        events = stream
        DispatchQueue.global(qos: .utility).async {
            do {
                var pending = Data()
                let decoder = JSONDecoder()
                // The engine keeps stdout open after preview while it waits
                // for a confirmation. Drain available bytes without waiting
                // for a full buffer or EOF.
                while true {
                    let chunk = output.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    pending.append(chunk)
                    guard pending.count < 2_097_152 else { throw EngineError.invalidReply }
                    while let end = pending.firstIndex(of: 10) {
                        let line = pending.prefix(upTo: end)
                        let event = try decoder.decode(CleanEvent.self, from: line)
                        sink.yield(event)
                        pending.removeSubrange(...end)
                    }
                }
                child.waitUntilExit()
                guard pending.isEmpty else { throw EngineError.invalidReply }
                guard child.terminationStatus == 0 else { throw EngineError.failed(child.terminationStatus) }
                sink.finish()
            } catch {
                if child.isRunning { child.terminate() }
                sink.finish(throwing: error)
            }
        }
    }

    func submit(_ ids: Set<Int>) throws {
        guard !sent, !ids.isEmpty, process.isRunning else { throw EngineError.invalidReply }
        sent = true
        let selection = ids.sorted().map(String.init).joined(separator: " ")
        // A preview may expire between isRunning and write. Block SIGPIPE
        // on the writer thread so a closed pipe reports EPIPE, not app exit.
        var mask = sigset_t()
        var previous = sigset_t()
        sigemptyset(&mask)
        sigaddset(&mask, SIGPIPE)
        pthread_sigmask(SIG_BLOCK, &mask, &previous)
        defer {
            var waiting = sigset_t()
            sigpending(&waiting)
            if sigismember(&waiting, SIGPIPE) == 1 {
                var signal: Int32 = 0
                sigwait(&mask, &signal)
            }
            pthread_sigmask(SIG_SETMASK, &previous, nil)
            try? input.close()
        }
        try input.write(contentsOf: Data("apply \(selection)\n".utf8))
    }

    func cancel() {
        if sent {
            if process.isRunning { process.terminate() }
        } else {
            try? input.close()
            if process.isRunning { process.terminate() }
        }
    }
}
