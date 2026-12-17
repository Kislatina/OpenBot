import Foundation

/// A single provider turn. Only stdout can carry structured events.
final class DevelopmentProcess: Sendable {
    enum Output: Sendable {
        case line(String), diagnostic(String), exit(Int32)
    }

    private let child = Process()
    var pid: Int32 { child.processIdentifier }

    func run(executable: URL, directory: URL, cli: DevelopmentCLI, input: String) throws -> AsyncStream<Output> {
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        child.currentDirectoryURL = directory
        child.executableURL = executable
        child.environment = cli.environment
        child.arguments = cli.arguments
        child.standardInput = stdin
        child.standardOutput = stdout
        child.standardError = stderr
        try child.run()
        let (stream, sink) = AsyncStream<Output>.makeStream()
        let reads = DispatchGroup()
        for (pipe, diagnostic) in [(stdout, false), (stderr, true)] {
            DispatchQueue.global(qos: .utility).async(group: reads) {
                var buffer = Data()
                var tooLong = false
                while true {
                    let chunk = pipe.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let end = buffer.firstIndex(of: 10) {
                        if !tooLong {
                            let line = String(decoding: buffer[..<end], as: UTF8.self)
                            sink.yield(diagnostic ? .diagnostic(line) : .line(line))
                        }
                        buffer.removeSubrange(...end)
                        tooLong = false
                    }
                    if buffer.count > 2_000_000 {
                        tooLong = true
                        buffer.removeAll()
                    }
                }
                if !tooLong && !buffer.isEmpty {
                    let line = String(decoding: buffer, as: UTF8.self)
                    sink.yield(diagnostic ? .diagnostic(line) : .line(line))
                }
            }
        }
        DispatchQueue.global(qos: .utility).async { [child] in
            let writer = stdin.fileHandleForWriting
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            try? writer.write(contentsOf: Data(input.utf8))
            try? writer.close()
            child.waitUntilExit()
            reads.wait()
            sink.yield(.exit(child.terminationStatus))
            sink.finish()
        }
        return stream
    }

    func stop() {
        let id = pid
        guard id > 1, child.isRunning else { return }
        let group = getpgid(id) == id
        kill(group ? -id : id, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [child] in
            if child.isRunning { kill(group ? -id : id, SIGKILL) }
        }
    }
}
