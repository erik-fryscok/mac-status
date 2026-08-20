import XCTest
@testable import MacStatus

actor ScriptedRunner: CommandRunning {
    private var responses: [CommandResult]
    private var recordedRequests: [CommandRequest] = []

    init(responses: [CommandResult]) {
        self.responses = responses
    }

    func run(_ request: CommandRequest) async throws -> CommandResult {
        recordedRequests.append(request)
        guard !responses.isEmpty else {
            throw IntegrationError.commandFailed("No scripted response")
        }
        return responses.removeFirst()
    }

    func requests() -> [CommandRequest] { recordedRequests }
}

actor FakeObsidianService: ObsidianServicing {
    var value: Result<ObsidianStatus, IntegrationError>
    var setCalls: [Bool] = []

    init(_ value: Result<ObsidianStatus, IntegrationError>) { self.value = value }

    func status() async throws -> ObsidianStatus { try value.get() }
    func setEnabled(_ enabled: Bool) async throws { setCalls.append(enabled) }
    func setValue(_ value: Result<ObsidianStatus, IntegrationError>) { self.value = value }
    func calls() -> [Bool] { setCalls }
}

actor FakeWarpService: WarpServicing {
    var value: Result<WarpStatus, IntegrationError>

    init(_ value: Result<WarpStatus, IntegrationError>) { self.value = value }

    func status() async throws -> WarpStatus { try value.get() }
    func setConnected(_ connected: Bool) async throws {}
    func reauthenticate() async throws {}
}

actor FakeLocalAIService: LocalAIServicing {
    var value: Result<LocalAIStatus, IntegrationError>
    var loadCalls = 0

    init(_ value: Result<LocalAIStatus, IntegrationError>) { self.value = value }

    func status() async throws -> LocalAIStatus { try value.get() }
    func loadCodingModel() async throws {
        loadCalls += 1
        try await Task.sleep(nanoseconds: 30_000_000)
    }
    func unloadActiveModel() async throws {}
    func setAutoIdle(enabled: Bool) async throws {}
    func calls() -> Int { loadCalls }
}

@MainActor
final class FakeLoginItemManager: LoginItemManaging {
    var state: LoginItemState = .disabled
    var registerCalls = 0
    var unregisterCalls = 0
    var settingsCalls = 0

    func register() throws {
        registerCalls += 1
        state = .enabled
    }

    func unregister() throws {
        unregisterCalls += 1
        state = .disabled
    }

    func openSettings() {
        settingsCalls += 1
    }
}

@MainActor
final class MacStatusTests: XCTestCase {
    func testWarpStatusParsingHandlesKnownAndUnknownStates() {
        XCTAssertEqual(WarpService.parseStatus("Status update: Connected\n"), .connected)
        XCTAssertEqual(WarpService.parseStatus("Status update: Disconnected\n"), .disconnected)
        XCTAssertEqual(WarpService.parseStatus("Status update: Connecting\n"), .connecting)
        XCTAssertEqual(WarpService.parseStatus("unexpected output"), .unknown("unexpected output"))
    }

    func testLocalAIStatusDecodesLoadedAndUnknownReadiness() throws {
        let loaded = try decodeLocalAI(readiness: "loaded", activeModel: "coder-32b-q4")
        XCTAssertEqual(loaded.activeModel?.id, "coder-32b-q4")
        XCTAssertFalse(loaded.isOffline)
        XCTAssertEqual(loaded.autoIdleSummary, "Auto-idle on (15m)")

        let unknown = try decodeLocalAI(readiness: "future-state", activeModel: nil)
        XCTAssertEqual(unknown.modelSummary, "Future-State")
        XCTAssertFalse(unknown.isOffline)
    }

    func testLocalAIStatusRejectsMalformedJSON() async {
        let runner = ScriptedRunner(responses: [CommandResult(stdout: "not-json", stderr: "", exitCode: 0)])
        let service = LocalAIService(paths: LocalAIPaths(pythonPath: "/bin/echo", labPath: "/bin/echo"), runner: runner)
        do {
            _ = try await service.status()
            XCTFail("Expected malformed JSON")
        } catch let error as IntegrationError {
            XCTAssertEqual(error, .malformedResponse("Local AI Lab returned invalid status JSON: The data couldn’t be read because it isn’t in the correct format."))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testObsidianWritesDisabledMarkerAndQueriesLaunchAgent() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let runner = ScriptedRunner(responses: [CommandResult(stdout: "", stderr: "", exitCode: 0)])
        let paths = ObsidianPaths(stateDirectory: directory, launchctlPath: "/bin/echo", serviceLabel: "test.agent")
        let service = ObsidianService(paths: paths, runner: runner)

        try await service.setEnabled(false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.disabledFile.path))
        let status = try await service.status()
        XCTAssertFalse(status.enabled)
        XCTAssertTrue(status.launchAgentLoaded)
        let requests = await runner.requests()
        XCTAssertEqual(requests.first?.arguments.first, "print")
    }

    func testWarpOnlyPersistsDesiredStateAfterSuccessfulConvergence() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let runner = ScriptedRunner(responses: [
            CommandResult(stdout: "Status update: Disconnected", stderr: "", exitCode: 0),
            CommandResult(stdout: "", stderr: "", exitCode: 0),
            CommandResult(stdout: "Status update: Connected", stderr: "", exitCode: 0),
        ])
        let paths = WarpPaths(cliPath: "/bin/echo", desiredStateFile: directory.appendingPathComponent("desired"))
        let service = WarpService(paths: paths, runner: runner, pollAttempts: 1, pollIntervalNanoseconds: 0)

        try await service.setConnected(true)
        XCTAssertEqual(try String(contentsOf: paths.desiredStateFile, encoding: .utf8), "connected\n")
        let requests = await runner.requests()
        XCTAssertEqual(requests.map(\.arguments), [["status"], ["connect"], ["status"]])
    }

    func testWarpDoesNotPersistDesiredStateWhenItCannotConverge() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let runner = ScriptedRunner(responses: [
            CommandResult(stdout: "Status update: Disconnected", stderr: "", exitCode: 0),
            CommandResult(stdout: "", stderr: "", exitCode: 0),
            CommandResult(stdout: "Status update: Disconnected", stderr: "", exitCode: 0),
        ])
        let paths = WarpPaths(cliPath: "/bin/echo", desiredStateFile: directory.appendingPathComponent("desired"))
        let service = WarpService(paths: paths, runner: runner, pollAttempts: 1, pollIntervalNanoseconds: 0)

        do {
            try await service.setConnected(true)
            XCTFail("Expected WARP convergence timeout")
        } catch let error as IntegrationError {
            guard case .timedOut = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.desiredStateFile.path))
    }

    func testLocalAICommandsUseLabControlPlane() async throws {
        let runner = ScriptedRunner(responses: [
            CommandResult(stdout: "{}", stderr: "", exitCode: 0),
            CommandResult(stdout: "{}", stderr: "", exitCode: 0),
            CommandResult(stdout: "{}", stderr: "", exitCode: 0),
        ])
        let service = LocalAIService(paths: LocalAIPaths(pythonPath: "/bin/echo", labPath: "/bin/echo"), runner: runner)
        try await service.loadCodingModel()
        try await service.unloadActiveModel()
        try await service.setAutoIdle(enabled: true)
        let requests = await runner.requests()
        XCTAssertEqual(requests.map(\.arguments), [
            ["/bin/echo", "load", "coder"],
            ["/bin/echo", "unload-active"],
            ["/bin/echo", "auto-idle", "on"],
        ])
    }

    func testCoordinatorRetainsLastKnownStatusAndReportsRefreshError() async throws {
        let obsidian = FakeObsidianService(.success(ObsidianStatus(enabled: true, launchAgentLoaded: true)))
        let warp = FakeWarpService(.success(WarpStatus(connection: .connected, desiredState: .connected)))
        let local = FakeLocalAIService(.success(try decodeLocalAI(readiness: "unloaded", activeModel: nil)))
        let coordinator = StatusCoordinator(obsidianService: obsidian, warpService: warp, localAIService: local)

        await coordinator.refresh()
        XCTAssertEqual(coordinator.obsidian?.enabled, true)
        await obsidian.setValue(.failure(.unavailable("launchctl missing")))
        await coordinator.refresh()
        XCTAssertEqual(coordinator.obsidian?.enabled, true)
        XCTAssertEqual(coordinator.errors[.obsidian], "launchctl missing")
        XCTAssertEqual(coordinator.aggregateHealth, .warning)
    }

    func testCoordinatorSerializesDuplicateLocalAIAction() async throws {
        let obsidian = FakeObsidianService(.success(ObsidianStatus(enabled: false, launchAgentLoaded: true)))
        let warp = FakeWarpService(.success(WarpStatus(connection: .disconnected, desiredState: .disconnected)))
        let local = FakeLocalAIService(.success(try decodeLocalAI(readiness: "unloaded", activeModel: nil)))
        let coordinator = StatusCoordinator(obsidianService: obsidian, warpService: warp, localAIService: local)

        async let first: Void = coordinator.loadCodingModel()
        async let second: Void = coordinator.loadCodingModel()
        _ = await (first, second)
        let callCount = await local.calls()
        XCTAssertEqual(callCount, 1)
    }

    func testLoginItemControllerRegistersOnceAndMapsUserToggle() {
        let suiteName = "MacStatusTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let manager = FakeLoginItemManager()
        let controller = LoginItemController(manager: manager, defaults: defaults)

        controller.enableByDefaultOnce()
        XCTAssertEqual(manager.registerCalls, 1)
        XCTAssertEqual(controller.state, .enabled)
        controller.enableByDefaultOnce()
        XCTAssertEqual(manager.registerCalls, 1)
        controller.setEnabled(false)
        XCTAssertEqual(manager.unregisterCalls, 1)
        XCTAssertEqual(controller.state, .disabled)
    }

    private func decodeLocalAI(readiness: String, activeModel: String?) throws -> LocalAIStatus {
        let active: String
        if let activeModel {
            active = "\"active_model\": {\"id\": \"\(activeModel)\", \"state\": \"loaded\", \"failed\": false, \"embedding\": false},"
        } else {
            active = "\"active_model\": null,"
        }
        let json = """
        {
          "service": {"label": "com.erik.local-ai-lab", "installed": true, "loaded": true, "pid": 1, "pid_running": true},
          "api": {"base_url": "http://127.0.0.1:8080/v1", "ready": true, "error": null},
          "preferences": {"auto_idle_enabled": true, "auto_idle_seconds": 900, "manual_unloaded": false},
          "effective_auto_idle_seconds": 900,
          "default_model": "coder-32b-q4",
          \(active)
          "readiness": "\(readiness)",
          "models": []
        }
        """
        return try JSONDecoder().decode(LocalAIStatus.self, from: Data(json.utf8))
    }
}
