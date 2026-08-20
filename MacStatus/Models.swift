import Foundation

enum IntegrationID: String, CaseIterable, Sendable {
    case obsidian
    case warp
    case localAI
}

enum AggregateHealth: Equatable, Sendable {
    case healthy
    case working
    case warning
}

struct ObsidianStatus: Equatable, Sendable {
    var enabled: Bool
    var launchAgentLoaded: Bool

    var summary: String {
        if enabled {
            return launchAgentLoaded ? "Enabled · Agent loaded" : "Enabled · Agent not loaded"
        }
        return launchAgentLoaded ? "Disabled · Agent loaded" : "Disabled · Agent not loaded"
    }

    var hasDrift: Bool {
        enabled && !launchAgentLoaded
    }
}

enum WarpConnection: Equatable, Sendable {
    case connected
    case disconnected
    case connecting
    case unknown(String)

    var summary: String {
        switch self {
        case .connected: "Connected"
        case .disconnected: "Disconnected"
        case .connecting: "Connecting"
        case .unknown(let value): value.isEmpty ? "Unknown" : value
        }
    }

    var isUnknown: Bool {
        if case .unknown = self { return true }
        return false
    }
}

enum WarpDesiredState: String, Equatable, Sendable {
    case connected
    case disconnected
}

struct WarpStatus: Equatable, Sendable {
    var connection: WarpConnection
    var desiredState: WarpDesiredState?

    var isConnected: Bool {
        connection == .connected
    }

    var hasDrift: Bool {
        guard let desiredState else { return false }
        return switch (desiredState, connection) {
        case (.connected, .connected), (.disconnected, .disconnected): false
        case (_, .connecting): false
        default: true
        }
    }
}

struct LocalAIStatus: Codable, Equatable, Sendable {
    struct Service: Codable, Equatable, Sendable {
        var label: String
        var installed: Bool
        var loaded: Bool
        var pid: Int?
        var pidRunning: Bool
    }

    struct API: Codable, Equatable, Sendable {
        var baseURL: String
        var ready: Bool
        var error: String?
    }

    struct Preferences: Codable, Equatable, Sendable {
        var autoIdleEnabled: Bool
        var autoIdleSeconds: Int
        var manualUnloaded: Bool
    }

    struct Model: Codable, Equatable, Sendable {
        var id: String
        var state: String
        var failed: Bool
        var embedding: Bool
    }

    var service: Service
    var api: API
    var preferences: Preferences
    var effectiveAutoIdleSeconds: Int?
    var defaultModel: String
    var activeModel: Model?
    var readiness: String
    var models: [Model]

    var isOffline: Bool {
        readiness.caseInsensitiveCompare("offline") == .orderedSame || !api.ready
    }

    var modelSummary: String {
        if let activeModel {
            return "\(activeModel.id) · \(activeModel.state.capitalized)"
        }
        return readiness.replacingOccurrences(of: "_", with: " ").capitalized
    }

    var autoIdleSummary: String {
        guard preferences.autoIdleEnabled else { return "Auto-idle off" }
        return "Auto-idle on (\(max(1, preferences.autoIdleSeconds / 60))m)"
    }
}

extension LocalAIStatus.Service {
    enum CodingKeys: String, CodingKey {
        case label, installed, loaded, pid
        case pidRunning = "pid_running"
    }
}

extension LocalAIStatus.API {
    enum CodingKeys: String, CodingKey {
        case ready, error
        case baseURL = "base_url"
    }
}

extension LocalAIStatus.Preferences {
    enum CodingKeys: String, CodingKey {
        case autoIdleEnabled = "auto_idle_enabled"
        case autoIdleSeconds = "auto_idle_seconds"
        case manualUnloaded = "manual_unloaded"
    }
}

extension LocalAIStatus {
    enum CodingKeys: String, CodingKey {
        case service, api, preferences, readiness, models
        case effectiveAutoIdleSeconds = "effective_auto_idle_seconds"
        case defaultModel = "default_model"
        case activeModel = "active_model"
    }
}

enum IntegrationError: LocalizedError, Equatable, Sendable {
    case unavailable(String)
    case commandFailed(String)
    case malformedResponse(String)
    case timedOut(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let message), .commandFailed(let message), .malformedResponse(let message), .timedOut(let message):
            message
        }
    }
}
