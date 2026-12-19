import SwiftUI
import HawkSources

public struct ConnectedLibrariesSettingsView: View {
    @State private var google = GoogleMusicSyncManager.shared
    @State private var collections: [ConnectedCollection] = []
    @State private var showingDisconnect = false
    @State private var errorMessage: String?
    @AppStorage("hawk_google_auto_sync") private var autoSync = true

    public init() {}

    public var body: some View {
        List {
            Section("YouTube Music") {
                HStack {
                    Label("Google / YouTube Music", systemImage: "play.rectangle.fill")
                    Spacer()
                    Text(google.isConnected ? "Connected" : "Not connected")
                        .font(.caption)
                        .foregroundColor(google.isConnected ? .green : HawkTheme.textSecondary)
                }
                if google.isConnected {
                    Toggle("Automatic refresh", isOn: $autoSync)
                        .onChange(of: autoSync) { _, value in google.isAutoSyncEnabled = value }
                    LabeledContent("Last synced", value: google.lastSyncDate?.formatted(date: .abbreviated, time: .shortened) ?? "Never")
                    Button {
                        Task {
                            await google.syncNow()
                            await reloadCollections()
                        }
                    } label: {
                        Label(google.isSyncing ? "Syncing…" : "Sync Now", systemImage: "arrow.clockwise")
                    }
                    .disabled(google.isSyncing)
                    if let status = google.syncStatusMessage { Text(status).font(.footnote) }
                    Button("Reconnect") {
                        Task { await connectGoogle() }
                    }
                    Button("Disconnect", role: .destructive) { showingDisconnect = true }
                } else {
                    Button("Connect Google") {
                        Task { await connectGoogle() }
                    }
                }
                Text("Imports liked music videos and playlists exposed by YouTube Data API v3. YouTube Music generated mixes, saved third-party collections, and native recommendations are not exposed by the official API.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Spotify") {
                HStack {
                    Label("Spotify", systemImage: "music.note")
                    Spacer()
                    Text("Unavailable")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Spotify account sync and playlist links are unavailable. Import your own M3U or HAWK JSON files from Playlists.")
                DisclosureGroup("Connection details") {
                    Text(SpotifyConfiguration.diagnostic).font(.footnote)
                }
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Imported collections") {
                if collections.isEmpty {
                    Text("No connected collections imported yet")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(collections.filter { $0.stableAccountID == google.activeAccount?.stableAccountID && $0.provider == .youtube }) { collection in
                        NavigationLink {
                            ConnectedItemsView(collection: collection)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(collection.title)
                                Text("\(collection.occurrences.count) items · YouTube · Read-only")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                    }
                }
            }

            Section("HAWK recommendations") {
                Text("Generated on-device from eligible HAWK listening and local-library signals. Hidden tracks are excluded and artist repetition is limited. Provider feeds are not copied into recommendations unless an approved API grants that use.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Connected Libraries")
        .task(id: google.lastSyncDate) { await reloadCollections() }
        .task(id: google.activeAccount) {
            google.isAutoSyncEnabled = autoSync
            await reloadCollections()
        }
        .confirmationDialog("Disconnect Google?", isPresented: $showingDisconnect, titleVisibility: .visible) {
            Button("Disconnect and remove imported provider data", role: .destructive) {
                Task {
                    // Credential removal is handled by the existing secure Google manager.
                    // Provider snapshots are removed only after explicit confirmation here.
                    await google.disconnect()
                    collections = []
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("HAWK-owned playlists, favourites, history, downloads and playback state are preserved.")
        }
        .alert("Connected Libraries", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "Unknown error")
        }
    }

    @MainActor
    private func connectGoogle() async {
        do {
            try await google.startGoogleSignIn()
            await reloadCollections()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func reloadCollections() async {
        collections = []
        guard let account = google.activeAccount else { return }
        let snapshot = await ConnectedLibraryStore.shared.collections(for: account)
        guard google.activeAccount == account else { return }
        collections = snapshot
    }
}

private struct ConnectedItemsView: View {
    let collection: ConnectedCollection
    @State private var query = ""

    private var matches: [ConnectedTrackOccurrence] {
        guard !query.isEmpty else { return collection.occurrences }
        return collection.occurrences.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        Group {
            if GoogleMusicSyncManager.shared.activeAccount?.stableAccountID != collection.stableAccountID {
                Text("This account is no longer connected.")
            } else {
                let items = matches
                List {
                    if let url = collection.sourceURL {
                        Link("Open playlist on YouTube", destination: url)
                    }
                    if items.isEmpty {
                        Text(query.isEmpty ? "No imported items" : "No matches")
                    }
                    ForEach(items) { row in
                        if row.isAvailable, let url = row.sourceURL {
                            Link(destination: url) { label(row) }
                                .accessibilityHint("Opens YouTube")
                        } else {
                            label(row)
                        }
                    }
                }
                .searchable(text: $query, prompt: "Title or artist")
            }
        }
        .navigationTitle(collection.title)
    }

    private func label(_ row: ConnectedTrackOccurrence) -> some View {
        VStack(alignment: .leading) {
            Text(row.title)
            Text(row.isAvailable && row.sourceURL != nil ? row.artist : "Unavailable on YouTube")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
