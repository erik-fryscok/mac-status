import Foundation

struct CommandRequest: Sendable, Equatable {
    var executable: String
    var arguments: [String]
    var timeout: TimeInterval
    var environment: [String: String] = [:]
    var allowFailure: Bool = false

    init(executable: String, arguments: [String], timeout: TimeInterval, environment: [String: String] = [:], allowFailure: Bool = false) {
        self.executable = executable
        self.arguments = arguments
        self.timeout = timeout
        self.environment = environment
        self.allowFailure = allowFailure
    }
}

struct CommandResult: Sendable, Equatable {
    var stdout: String
    var stderr: String
    var exitCode: Int32
}

protocol CommandRunning: Sendable {
    func run(_ request: CommandRequest) async throws -> CommandResult
}

actor ProcessCommandRunner: CommandRunning {
    func run(_ request: CommandRequest) async throws -> CommandResult {
        guard FileManager.default.isExecutableFile(atPath: request.executable) else {
            throw IntegrationError.unavailable("Required command is unavailable: \(request.executable)")
        }

        return try await Task.detached(priority: .utility) {
            let process = Process()
            let stdout = Pipe()
            let stderr = Pipe()
            process.executableURL = URL(fileURLWithPath: request.executable)
            process.arguments = request.arguments
            process.standardOutput = stdout
            process.standardError = stderr
            var environment = ProcessInfo.processInfo.environment
            request.environment.forEach { environment[$0.key] = $0.value }
            process.environment = environment

            do {
                try process.run()
            } catch {
                throw IntegrationError.commandFailed("Could not start \(request.executable): \(error.localizedDescription)")
            }

            let deadline = Date().addingTimeInterval(request.timeout)
            while process.isRunning {
                if Date() >= deadline {
                    process.terminate()
                    process.waitUntilExit()
                    throw IntegrationError.timedOut("\(URL(fileURLWithPath: request.executable).lastPathComponent) timed out after \(Int(request.timeout)) seconds")
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }

            let result = CommandResult(
                stdout: String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "",
                stderr: String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "",
                exitCode: process.terminationStatus
            )
            guard result.exitCode == 0 || request.allowFailure else {
                let message = [result.stderr, result.stdout]
                    .joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                throw IntegrationError.commandFailed(message.isEmpty ? "Command failed: \(request.executable)" : message)
            }
            return result
        }.value
    }
}
