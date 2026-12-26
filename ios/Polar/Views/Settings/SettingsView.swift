import SwiftUI
import SwiftData

public struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    public let showsDismissButton: Bool

    @State private var serverURL: String = ""
    @State private var apiKey: String = ""
    @State private var connectionStatus: String?
    @State private var isTesting: Bool = false
    @Bindable var syncManager = SyncManager.shared
    @Bindable var audioManager = AudioManager.shared

    public init(showsDismissButton: Bool = true) {
        self.showsDismissButton = showsDismissButton
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                HelvetTheme.canvas.ignoresSafeArea()

                Form {
                    Section("Polar Server") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Server URL")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(HelvetTheme.inkTertiary)
                            TextField("http://192.168.1.100:8080", text: $serverURL)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .keyboardType(.URL)
                                .foregroundStyle(HelvetTheme.inkPrimary)
                                .accessibilityIdentifier("helvet.settings.serverURL")
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("API Key")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(HelvetTheme.inkTertiary)
                            SecureField("Enter API Key", text: $apiKey)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .foregroundStyle(HelvetTheme.inkPrimary)
                        }

                        HStack {
                            Button("Test Connection") {
                                testConnection()
                            }
                            .font(.system(.callout, design: .rounded, weight: .semibold))
                            .foregroundStyle(HelvetTheme.accent)
                            .disabled(isTesting)

                            Spacer()

                            if isTesting {
                                ProgressView().scaleEffect(0.8)
                            } else if let status = connectionStatus {
                                HelvetStatusPill(
                                    status.contains("Connected") ? "Connected" : "Failed",
                                    kind: status.contains("Connected") ? .positive : .critical,
                                    onSurfaceBackground: true
                                )
                            }
                        }
                    }
                    .listRowBackground(HelvetTheme.surface)

                    Section {
                        Picker("Auto-Complete Threshold", selection: $audioManager.completionThresholdSeconds) {
                            Text("Off (100% only)").tag(0.0)
                            Text("15s remaining").tag(15.0)
                            Text("20s remaining").tag(20.0)
                            Text("30s remaining (Default)").tag(30.0)
                            Text("45s remaining").tag(45.0)
                            Text("60s remaining").tag(60.0)
                        }
                        .tint(HelvetTheme.inkPrimary)
                    } header: {
                        Text("Playback")
                    } footer: {
                        Text("When pausing or switching episodes within this remaining time (clamped to 5% for episodes under 10 min), Polar marks the episode completed and removes it from your queue.")
                            .font(.caption)
                            .foregroundStyle(HelvetTheme.inkTertiary)
                    }
                    .listRowBackground(HelvetTheme.surface)

                    Section("Device & Sync") {
                        HStack {
                            Text("Sync Status")
                                .foregroundStyle(HelvetTheme.inkPrimary)
                            Spacer()
                            HelvetStatusPill(
                                syncManager.isSyncing ? "Syncing" : (syncManager.syncError == nil ? "Ready" : "Error"),
                                kind: syncManager.isSyncing ? .warning : (syncManager.syncError == nil ? .positive : .critical),
                                onSurfaceBackground: true
                            )
                        }
                        .accessibilityIdentifier("helvet.settings.syncStatus")

                        HStack {
                            Text("Device ID")
                                .foregroundStyle(HelvetTheme.inkPrimary)
                            Spacer()
                            Text(APIClient.shared.deviceId)
                                .font(.caption.monospaced())
                                .foregroundStyle(HelvetTheme.inkTertiary)
                        }

                        if let lastSync = syncManager.lastSyncTime {
                            HStack {
                                Text("Last Synced")
                                    .foregroundStyle(HelvetTheme.inkPrimary)
                                Spacer()
                                Text(lastSync.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(HelvetTheme.inkSecondary)
                            }
                        }

                        Button {
                            saveSettings()
                            Task {
                                await syncManager.sync(modelContext: modelContext)
                            }
                        } label: {
                            HStack {
                                Text("Sync Now")
                                    .font(.system(.callout, design: .rounded, weight: .semibold))
                                Spacer()
                                if syncManager.isSyncing {
                                    ProgressView().scaleEffect(0.8)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                }
                            }
                            .foregroundStyle(HelvetTheme.accent)
                        }
                    }
                    .listRowBackground(HelvetTheme.surface)

                    Section("About") {
                        HStack {
                            Text("Version")
                                .foregroundStyle(HelvetTheme.inkPrimary)
                            Spacer()
                            Text("2.0 (Helvet Chassis)")
                                .monospacedDigit()
                                .foregroundStyle(HelvetTheme.inkSecondary)
                        }
                        HStack {
                            Text("Architecture")
                                .foregroundStyle(HelvetTheme.inkPrimary)
                            Spacer()
                            Text("SwiftUI · SwiftData · AVPlayer")
                                .foregroundStyle(HelvetTheme.inkSecondary)
                        }
                    }
                    .listRowBackground(HelvetTheme.surface)
                }
                .scrollContentBackground(.hidden)
                #if targetEnvironment(macCatalyst)
                .frame(maxWidth: 760)
                #endif
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if showsDismissButton {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            saveSettings()
                            dismiss()
                        }
                        .font(.system(.callout, design: .rounded, weight: .semibold))
                        .foregroundStyle(HelvetTheme.inkPrimary)
                        .accessibilityIdentifier("helvet.settings.done")
                    }
                }
            }
            .onAppear {
                serverURL = APIClient.shared.serverURL
                apiKey = APIClient.shared.apiKey
            }
        }
    }

    private func saveSettings() {
        APIClient.shared.serverURL = serverURL
        APIClient.shared.apiKey = apiKey
    }

    private func testConnection() {
        saveSettings()
        isTesting = true
        connectionStatus = nil

        Task {
            do {
                _ = try await APIClient.shared.fetchStatsOverview()
                isTesting = false
                connectionStatus = "Connected Successfully"
            } catch {
                isTesting = false
                connectionStatus = "Failed: \(error.localizedDescription)"
            }
        }
    }
}
