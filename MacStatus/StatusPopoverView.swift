import AppKit
import SwiftUI

struct StatusPopoverView: View {
    @ObservedObject var coordinator: StatusCoordinator
    @ObservedObject var loginItem: LoginItemController

    var body: some View {
        VStack(spacing: 12) {
            header
            Divider()
            obsidianSection
            warpSection
            localAISection
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 380)
        .task { await coordinator.refresh() }
    }

    private var header: some View {
        HStack {
            Label("Mac Status", systemImage: coordinator.aggregateSymbol)
                .font(.headline)
            Spacer()
            if coordinator.isRefreshing {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private var obsidianSection: some View {
        StatusSection(title: "Obsidian", icon: "book.closed") {
            if let status = coordinator.obsidian {
                StatusDetail(text: status.summary, warning: status.hasDrift)
                Toggle("Daily note reminder", isOn: Binding(
                    get: { status.enabled },
                    set: { value in Task { await coordinator.setObsidianEnabled(value) } }
                ))
                .disabled(coordinator.busyIntegrations.contains(.obsidian))
            } else {
                StatusDetail(text: "Checking reminder status…")
            }
            IntegrationErrorView(message: coordinator.errors[.obsidian])
        }
    }

    private var warpSection: some View {
        StatusSection(title: "WARP", icon: "shield") {
            if let status = coordinator.warp {
                StatusDetail(
                    text: status.hasDrift ? "\(status.connection.summary) · Desired: \(status.desiredState?.rawValue ?? "unknown")" : status.connection.summary,
                    warning: status.hasDrift || status.connection.isUnknown
                )
                Toggle("Connected", isOn: Binding(
                    get: { status.isConnected },
                    set: { value in Task { await coordinator.setWarpConnected(value) } }
                ))
                .disabled(coordinator.busyIntegrations.contains(.warp) || status.connection == .connecting)
                Button("Reauthenticate") {
                    Task { await coordinator.reauthenticateWarp() }
                }
                .disabled(coordinator.busyIntegrations.contains(.warp))
            } else {
                StatusDetail(text: "Checking WARP status…")
            }
            IntegrationErrorView(message: coordinator.errors[.warp])
        }
    }

    private var localAISection: some View {
        StatusSection(title: "Local AI Lab", icon: "brain") {
            if let status = coordinator.localAI {
                StatusDetail(text: "\(status.modelSummary) · \(status.autoIdleSummary)", warning: status.isOffline)
                HStack {
                    Button(status.activeModel == nil ? "Load coding model" : "Unload active model") {
                        Task {
                            if status.activeModel == nil {
                                await coordinator.loadCodingModel()
                            } else {
                                await coordinator.unloadActiveModel()
                            }
                        }
                    }
                    .disabled(coordinator.busyIntegrations.contains(.localAI))
                    Spacer()
                }
                Toggle("Auto-idle", isOn: Binding(
                    get: { status.preferences.autoIdleEnabled },
                    set: { value in Task { await coordinator.setAutoIdle(value) } }
                ))
                .disabled(coordinator.busyIntegrations.contains(.localAI))
            } else {
                StatusDetail(text: "Checking Local AI Lab…")
            }
            IntegrationErrorView(message: coordinator.errors[.localAI])
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                if let lastUpdated = coordinator.lastUpdated {
                    Text("Updated \(lastUpdated, style: .relative)")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                } else {
                    Text("Not updated yet")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
                Spacer()
                Button {
                    Task { await coordinator.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(coordinator.isRefreshing)
            }

            Toggle("Launch at login", isOn: Binding(
                get: { loginItem.state == .enabled },
                set: { loginItem.setEnabled($0) }
            ))

            if loginItem.state == .requiresApproval {
                Button("Approve in Login Items Settings") { loginItem.openSettings() }
                    .font(.caption)
            }
            if let errorMessage = loginItem.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Quit Mac Status") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.borderless)
            }
        }
    }
}

private struct StatusSection<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StatusDetail: View {
    let text: String
    var warning = false

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(warning ? .orange : .secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct IntegrationErrorView: View {
    let message: String?

    var body: some View {
        if let message {
            Text(message)
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
