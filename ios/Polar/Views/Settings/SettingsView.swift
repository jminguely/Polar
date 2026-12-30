import SwiftUI
import SwiftData
import UniformTypeIdentifiers

private struct PolarExportFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .xml] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

public struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    public let showsDismissButton: Bool

    @Bindable var syncManager = SyncManager.shared
    @Bindable var audioManager = AudioManager.shared
    @Bindable var playbackSync = PlaybackSyncManager.shared

    @State private var showImporter: Bool = false
    @State private var exportDocument: PolarExportFile? = nil
    @State private var exportContentType: UTType = .json
    @State private var exportFilename: String = "polar-backup.json"
    @State private var showExporter: Bool = false
    @State private var statusBanner: String? = nil
    @State private var isStatusError: Bool = false

    public init(showsDismissButton: Bool = true) {
        self.showsDismissButton = showsDismissButton
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                HelvetTheme.canvas.ignoresSafeArea()

                Form {
                    // Section 1: iCloud & Live Handoff
                    Section {
                        HStack {
                            Text("iCloud Sync")
                                .foregroundStyle(HelvetTheme.inkPrimary)
                            Spacer()
                            HelvetStatusPill(
                                syncManager.iCloudStatusLabel,
                                kind: syncManager.isICloudAvailable ? .positive : .warning,
                                onSurfaceBackground: true
                            )
                        }
                        .accessibilityIdentifier("helvet.settings.syncStatus")

                        HStack {
                            Text("Live Handoff")
                                .foregroundStyle(HelvetTheme.inkPrimary)
                            Spacer()
                            if let firstPeer = playbackSync.connectedLocalPeers.first {
                                HelvetStatusPill(
                                    "Nearby · \(firstPeer)",
                                    kind: .positive,
                                    onSurfaceBackground: true
                                )
                            } else {
                                HelvetStatusPill(
                                    "iCloud Push Ready",
                                    kind: .info,
                                    onSurfaceBackground: true
                                )
                            }
                        }

                        HStack {
                            Text("This Device")
                                .foregroundStyle(HelvetTheme.inkPrimary)
                            Spacer()
                            Text(APIClient.shared.deviceName)
                                .font(.subheadline)
                                .foregroundStyle(HelvetTheme.inkSecondary)
                        }

                        if let lastSync = syncManager.lastSyncTime {
                            HStack {
                                Text("Last Refreshed")
                                    .foregroundStyle(HelvetTheme.inkPrimary)
                                Spacer()
                                Text(lastSync.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(HelvetTheme.inkSecondary)
                            }
                        }

                        Button {
                            Task {
                                await syncManager.sync(modelContext: modelContext, force: true)
                            }
                        } label: {
                            HStack {
                                Text("Refresh Feeds & Sync Now")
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
                    } header: {
                        Text("iCloud & Handoff")
                    } footer: {
                        Text("Subscriptions, listening journal, queue, playlists, and progress sync privately via iCloud. Active playback handoffs happen instantaneously over local Wi-Fi and fall back to iCloud Push anywhere.")
                            .font(.caption)
                            .foregroundStyle(HelvetTheme.inkTertiary)
                    }
                    .listRowBackground(HelvetTheme.surface)

                    // Section 2: Playback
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

                    // Section 3: Open Backup & Migration (JSON & OPML)
                    Section {
                        Button {
                            showImporter = true
                        } label: {
                            HStack {
                                Label("Import Backup (JSON / OPML)", systemImage: "square.and.arrow.down")
                                    .font(.system(.callout, design: .rounded, weight: .semibold))
                                Spacer()
                            }
                            .foregroundStyle(HelvetTheme.accent)
                        }
                        .accessibilityIdentifier("helvet.settings.importBackup")

                        Button {
                            prepareJSONExport()
                        } label: {
                            HStack {
                                Label("Export Full Backup (JSON)", systemImage: "square.and.arrow.up")
                                    .font(.system(.callout, design: .rounded, weight: .medium))
                                Spacer()
                            }
                            .foregroundStyle(HelvetTheme.inkPrimary)
                        }

                        Button {
                            prepareOPMLExport()
                        } label: {
                            HStack {
                                Label("Export Subscriptions (OPML)", systemImage: "dot.radiowaves.up.forward")
                                    .font(.system(.callout, design: .rounded, weight: .medium))
                                Spacer()
                            }
                            .foregroundStyle(HelvetTheme.inkPrimary)
                        }

                        if let banner = statusBanner {
                            HStack(spacing: 8) {
                                MicroDot(isStatusError ? HelvetTheme.critical : HelvetTheme.positive, size: 6)
                                Text(banner)
                                    .font(.caption)
                                    .foregroundStyle(isStatusError ? HelvetTheme.critical : HelvetTheme.inkSecondary)
                            }
                        }
                    } header: {
                        Text("Backup & Migration")
                    } footer: {
                        Text("Your library and listening history are always portable. Import a polar-export.json file from Docker or any standard OPML feed list.")
                            .font(.caption)
                            .foregroundStyle(HelvetTheme.inkTertiary)
                    }
                    .listRowBackground(HelvetTheme.surface)

                    // Section 4: About
                    Section("About") {
                        HStack {
                            Text("Version")
                                .foregroundStyle(HelvetTheme.inkPrimary)
                            Spacer()
                            Text(appVersionString)
                                .monospacedDigit()
                                .foregroundStyle(HelvetTheme.inkSecondary)
                        }
                        #if targetEnvironment(macCatalyst)
                        Button {
                            MacUpdaterService.shared.checkForUpdates()
                        } label: {
                            HStack {
                                Text("Check for Updates…")
                                    .foregroundStyle(HelvetTheme.accent)
                                Spacer()
                                Image(systemName: "arrow.down.circle")
                                    .foregroundStyle(HelvetTheme.accent)
                            }
                        }
                        .disabled(!MacUpdaterService.shared.isAvailable)
                        #endif
                        HStack {
                            Text("Architecture")
                                .foregroundStyle(HelvetTheme.inkPrimary)
                            Spacer()
                            Text("SwiftUI · SwiftData · CloudKit")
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
                            dismiss()
                        }
                        .font(.system(.callout, design: .rounded, weight: .semibold))
                        .foregroundStyle(HelvetTheme.inkPrimary)
                        .accessibilityIdentifier("helvet.settings.done")
                    }
                }
            }
            .task {
                await syncManager.refreshICloudAccountStatus()
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.json, .xml, UTType(filenameExtension: "opml") ?? .xml],
                allowsMultipleSelection: false
            ) { result in
                handleImportResult(result)
            }
            .fileExporter(
                isPresented: $showExporter,
                document: exportDocument,
                contentType: exportContentType,
                defaultFilename: exportFilename
            ) { result in
                switch result {
                case .success:
                    isStatusError = false
                    statusBanner = "Exported \(exportFilename) successfully."
                case .failure(let err):
                    isStatusError = true
                    statusBanner = "Export failed: \(err.localizedDescription)"
                }
            }
        }
    }

    private func prepareJSONExport() {
        do {
            let data = try PolarBackupService.exportJSON(modelContext: modelContext)
            exportDocument = PolarExportFile(data: data)
            exportContentType = .json
            exportFilename = "polar-backup-\(dateStamp()).json"
            showExporter = true
        } catch {
            isStatusError = true
            statusBanner = "Could not create backup: \(error.localizedDescription)"
        }
    }

    private func prepareOPMLExport() {
        let data = PolarBackupService.exportOPML(modelContext: modelContext)
        exportDocument = PolarExportFile(data: data)
        exportContentType = .xml
        exportFilename = "polar-subscriptions-\(dateStamp()).opml"
        showExporter = true
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            isStatusError = true
            statusBanner = "Import cancelled or failed: \(err.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let ext = url.pathExtension.lowercased()
                if ext == "opml" || ext == "xml" {
                    let count = PolarBackupService.importOPML(data: data, modelContext: modelContext)
                    isStatusError = false
                    statusBanner = "Imported \(count) podcast subscriptions from OPML."
                } else {
                    let summary = try PolarBackupService.importJSON(data: data, modelContext: modelContext)
                    isStatusError = false
                    statusBanner = "Imported \(summary.podcasts) podcasts, \(summary.journalEntries) journal entries, \(summary.playlists) playlists."
                }
                Task {
                    await syncManager.sync(modelContext: modelContext, force: true)
                }
            } catch {
                isStatusError = true
                statusBanner = "Import failed: \(error.localizedDescription)"
            }
        }
    }

    private var appVersionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }

    private func dateStamp() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: Date())
    }
}
