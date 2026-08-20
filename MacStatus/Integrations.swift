import Foundation

protocol ObsidianServicing: Sendable {
    func status() async throws -> ObsidianStatus
    func setEnabled(_ enabled: Bool) async throws
}

protocol WarpServicing: Sendable {
    func status() async throws -> WarpStatus
    func setConnected(_ connected: Bool) async throws
    func reauthenticate() async throws
}

protocol LocalAIServicing: Sendable {
    func status() async throws -> LocalAIStatus
    func loadCodingModel() async throws
    func unloadActiveModel() async throws
    func setAutoIdle(enabled: Bool) async throws
}

struct ObsidianPaths: Sendable {
    var stateDirectory: URL
    var launchctlPath: String
    var serviceLabel: String

    static let live = ObsidianPaths(
        stateDirectory: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.erik.obsidian-daily-note-reminder", isDirectory: true),
        launchctlPath: "/bin/launchctl",
        serviceLabel: "com.erik.obsidian-daily-note-reminder"
    )

    var disabledFile: URL { stateDirectory.appendingPathComponent("disabled") }
}

final class ObsidianService: ObsidianServicing, @unchecked Sendable {
    private let paths: ObsidianPaths
    private let runner: any CommandRunning
    private let fileManager: FileManager

    init(paths: ObsidianPaths = .live, runner: any CommandRunning = ProcessCommandRunner(), fileManager: FileManager = .default) {
        self.paths = paths
        self.runner = runner
        self.fileManager = fileManager
    }

    func status() async throws -> ObsidianStatus {
        let request = CommandRequest(
            executable: paths.launchctlPath,
            arguments: ["print", "gui/\(getuid())/\(paths.serviceLabel)"],
            timeout: 5,
            allowFailure: true
        )
        let result = try await runner.run(request)
        return ObsidianStatus(
            enabled: !fileManager.fileExists(atPath: paths.disabledFile.path),
            launchAgentLoaded: result.exitCode == 0
        )
    }

    func setEnabled(_ enabled: Bool) async throws {
        if enabled {
            if fileManager.fileExists(atPath: paths.disabledFile.path) {
                try fileManager.removeItem(at: paths.disabledFile)
            }
            _ = try await runner.run(CommandRequest(
                executable: paths.launchctlPath,
                arguments: ["kickstart", "-k", "gui/\(getuid())/\(paths.serviceLabel)"],
                timeout: 10,
                allowFailure: true
            ))
        } else {
            try fileManager.createDirectory(at: paths.stateDirectory, withIntermediateDirectories: true)
            let timestamp = ISO8601DateFormatter().string(from: Date())
            try "disabled_at=\(timestamp)\n".write(to: paths.disabledFile, atomically: true, encoding: .utf8)
        }
    }
}

struct WarpPaths: Sendable {
    var cliPath: String
    var desiredStateFile: URL

    static let live = WarpPaths(
        cliPath: "/usr/local/bin/warp-cli",
        desiredStateFile: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/warp-state/desired")
    )
}

final class WarpService: WarpServicing, @unchecked Sendable {
    private let paths: WarpPaths
    private let runner: any CommandRunning
    private let fileManager: FileManager
    private let pollAttempts: Int
    private let pollIntervalNanoseconds: UInt64

    init(
        paths: WarpPaths = .live,
        runner: any CommandRunning = ProcessCommandRunner(),
        fileManager: FileManager = .default,
        pollAttempts: Int = 80,
        pollIntervalNanoseconds: UInt64 = 250_000_000
    ) {
        self.paths = paths
        self.runner = runner
        self.fileManager = fileManager
        self.pollAttempts = pollAttempts
        self.pollIntervalNanoseconds = pollIntervalNanoseconds
    }

    func status() async throws -> WarpStatus {
        guard fileManager.isExecutableFile(atPath: paths.cliPath) else {
            throw IntegrationError.unavailable("WARP CLI is unavailable: \(paths.cliPath)")
        }
        let result = try await runner.run(CommandRequest(executable: paths.cliPath, arguments: ["status"], timeout: 5))
        return WarpStatus(connection: Self.parseStatus(result.stdout), desiredState: readDesiredState())
    }

    func setConnected(_ connected: Bool) async throws {
        let target: WarpConnection = connected ? .connected : .disconnected
        let current = try await status()
        if current.connection != target {
            _ = try await runner.run(CommandRequest(
                executable: paths.cliPath,
                arguments: [connected ? "connect" : "disconnect"],
                timeout: 10
            ))
        }

        for attempt in 0..<pollAttempts {
            let observed = try await status().connection
            if observed == target {
                try writeDesiredState(connected ? .connected : .disconnected)
                return
            }
            if attempt + 1 < pollAttempts && pollIntervalNanoseconds > 0 {
                try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
            }
        }
        throw IntegrationError.timedOut("WARP did not become \(connected ? "connected" : "disconnected") within 20 seconds")
    }

    func reauthenticate() async throws {
        _ = try await runner.run(CommandRequest(executable: paths.cliPath, arguments: ["access-reauth"], timeout: 25))
    }

    static func parseStatus(_ output: String) -> WarpConnection {
        let normalized = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = normalized.lowercased()
        if lowered.contains("disconnected") { return .disconnected }
        if lowered.contains("connected") { return .connected }
        if lowered.contains("connecting") || lowered.contains("registration") { return .connecting }
        return .unknown(normalized)
    }

    private func readDesiredState() -> WarpDesiredState? {
        guard let text = try? String(contentsOf: paths.desiredStateFile, encoding: .utf8) else { return nil }
        return WarpDesiredState(rawValue: text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    private func writeDesiredState(_ state: WarpDesiredState) throws {
        try fileManager.createDirectory(at: paths.desiredStateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "\(state.rawValue)\n".write(to: paths.desiredStateFile, atomically: true, encoding: .utf8)
    }
}

struct LocalAIPaths: Sendable {
    var pythonPath: String
    var labPath: String

    static let live = LocalAIPaths(
        pythonPath: "/usr/bin/python3",
        labPath: "/Users/erik/Developer/local-ai-lab/scripts/lab"
    )
}

final class LocalAIService: LocalAIServicing, @unchecked Sendable {
    private let paths: LocalAIPaths
    private let runner: any CommandRunning
    private let fileManager: FileManager

    init(paths: LocalAIPaths = .live, runner: any CommandRunning = ProcessCommandRunner(), fileManager: FileManager = .default) {
        self.paths = paths
        self.runner = runner
        self.fileManager = fileManager
    }

    func status() async throws -> LocalAIStatus {
        try validatePaths()
        let result = try await runLab(["status", "--format", "json"], timeout: 8)
        do {
            return try JSONDecoder().decode(LocalAIStatus.self, from: Data(result.stdout.utf8))
        } catch {
            throw IntegrationError.malformedResponse("Local AI Lab returned invalid status JSON: \(error.localizedDescription)")
        }
    }

    func loadCodingModel() async throws {
        try validatePaths()
        _ = try await runLab(["load", "coder"], timeout: 920)
    }

    func unloadActiveModel() async throws {
        try validatePaths()
        _ = try await runLab(["unload-active"], timeout: 320)
    }

    func setAutoIdle(enabled: Bool) async throws {
        try validatePaths()
        _ = try await runLab(["auto-idle", enabled ? "on" : "off"], timeout: 190)
    }

    private func validatePaths() throws {
        guard fileManager.isExecutableFile(atPath: paths.pythonPath) else {
            throw IntegrationError.unavailable("Python is unavailable: \(paths.pythonPath)")
        }
        guard fileManager.fileExists(atPath: paths.labPath) else {
            throw IntegrationError.unavailable("Local AI Lab is unavailable: \(paths.labPath)")
        }
    }

    private func runLab(_ arguments: [String], timeout: TimeInterval) async throws -> CommandResult {
        try await runner.run(CommandRequest(
            executable: paths.pythonPath,
            arguments: [paths.labPath] + arguments,
            timeout: timeout,
            environment: ["HOME": FileManager.default.homeDirectoryForCurrentUser.path]
        ))
    }
}
