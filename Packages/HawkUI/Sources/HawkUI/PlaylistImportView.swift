import SwiftUI
import UniformTypeIdentifiers
import HawkCore
import HawkSources

/// Dedicated playlist portability interface providing file/URL import, track matching, and interactive preview.
public struct PlaylistImportView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var importSourceTab: Int = 0 // 0: URL, 1: File
    @State private var urlInput: String = ""
    @State private var isProcessing: Bool = false
    @State private var progressMessage: String = ""
    @State private var importResult: PlaylistImportResult?
    @State private var editablePlaylistTitle: String = ""
    @State private var showFilePicker: Bool = false
    @State private var errorMessage: String?
    @State private var approvedAmbiguousTrackIDs: Set<Int> = []

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                HawkTheme.darkBackground.ignoresSafeArea()

                VStack(spacing: 0) {
                    if let result = importResult {
                        // MARK: - Step 2: Interactive Match Preview & Confirmation
                        previewContent(result: result)
                    } else {
                        // MARK: - Step 1: Input Source (Link or File)
                        inputSelectionContent
                    }
                }
            }
            .navigationTitle("Import Playlist")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundColor(HawkTheme.textSecondary)
                }
            }
            .fileImporter(
                isPresented: $showFilePicker,
                allowedContentTypes: [.item],
                allowsMultipleSelection: false
            ) { result in
                handleFilePicked(result: result)
            }
        }
    }

    // MARK: - Step 1 Content
    private var inputSelectionContent: some View {
        VStack(spacing: 24) {
            Picker("Source", selection: $importSourceTab) {
                Text("Playlist URL").tag(0)
                Text("Playlist File (.m3u/.json)").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 16)

            if importSourceTab == 0 {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Enter Public Playlist Link")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(HawkTheme.textPrimary)

                    TextField("https://open.spotify.com/playlist/...", text: $urlInput)
                        .padding()
                        .background(HawkTheme.cardBackground)
                        .cornerRadius(12)
                        .foregroundColor(HawkTheme.textPrimary)
                        .autocorrectionDisabled()
#if os(iOS)
                        .textInputAutocapitalization(.never)
#endif

                    Text("Supports Spotify playlist metadata and public HTTPS M3U/M3U8 or HAWK JSON files.")
                        .font(.caption)
                        .foregroundColor(HawkTheme.textTertiary)

                    if let err = errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                    }

                    Button {
                        processURLInput()
                    } label: {
                        HStack {
                            if isProcessing {
                                ProgressView()
                                    .tint(.white)
                                    .padding(.trailing, 6)
                            }
                            Text(isProcessing ? progressMessage : "Fetch & Match Tracks")
                                .font(.headline)
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(urlInput.trimmingCharacters(in: .whitespaces).isEmpty ? Color.gray.opacity(0.3) : HawkTheme.primaryAccent)
                        .cornerRadius(12)
                    }
                    .disabled(urlInput.trimmingCharacters(in: .whitespaces).isEmpty || isProcessing)
                    .padding(.top, 10)
                }
                .padding(.horizontal)
            } else {
                VStack(spacing: 20) {
                    Image(systemName: "doc.badge.plus")
                        .font(.system(size: 48))
                        .foregroundColor(HawkTheme.primaryAccent)
                        .padding(.top, 20)

                    Text("Import Local Playlist File")
                        .font(.headline)
                        .foregroundColor(HawkTheme.textPrimary)

                    Text("Select an M3U, M3U8, or JSON playlist file from your device Files app or iCloud Drive.")
                        .font(.caption)
                        .foregroundColor(HawkTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)

                    Button {
                        showFilePicker = true
                    } label: {
                        Label("Choose Playlist File", systemImage: "folder")
                            .font(.headline)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(HawkTheme.primaryAccent)
                            .cornerRadius(12)
                    }
                    .padding(.horizontal)
                    .padding(.top, 10)

                    if isProcessing {
                        ProgressView(progressMessage)
                            .tint(HawkTheme.primaryAccent)
                            .foregroundColor(HawkTheme.textSecondary)
                    }

                    if let err = errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }
            }

            Spacer()
        }
    }

    // MARK: - Step 2 Preview Content
    private func previewContent(result: PlaylistImportResult) -> some View {
        VStack(spacing: 16) {
            // Header stats
            VStack(alignment: .leading, spacing: 8) {
                TextField("Playlist Name", text: $editablePlaylistTitle)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(HawkTheme.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(HawkTheme.cardBackground)
                    .cornerRadius(8)

                HStack(spacing: 12) {
                    badge(title: "\(result.matchedTracks.count) Matched", color: .green)
                    if !result.ambiguousTracks.isEmpty {
                        badge(title: "\(result.ambiguousTracks.count) Review", color: .orange)
                    }
                    if !result.missingTracks.isEmpty {
                        badge(title: "\(result.missingTracks.count) Unavailable", color: .gray)
                    }
                }
                .padding(.top, 2)
            }
            .padding(.horizontal)
            .padding(.top, 12)

            // Tracks Preview List
            List {
                Section(header: Text("Matched Songs (\(result.matchedTracks.count))").foregroundColor(HawkTheme.textSecondary)) {
                    ForEach(result.matchedTracks) { song in
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundColor(HawkTheme.textPrimary)
                                    .lineLimit(1)
                                Text(song.artist)
                                    .font(.system(size: 13))
                                    .foregroundColor(HawkTheme.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                if !result.ambiguousTracks.isEmpty {
                    Section(header: Text("Ambiguous Matches (\(result.ambiguousTracks.count))").foregroundColor(HawkTheme.textSecondary)) {
                        ForEach(result.ambiguousTracks) { item in
                            Button {
                                if approvedAmbiguousTrackIDs.contains(item.id) { approvedAmbiguousTrackIDs.remove(item.id) }
                                else { approvedAmbiguousTrackIDs.insert(item.id) }
                            } label: { HStack {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.orange)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundColor(HawkTheme.textPrimary)
                                    Text("\(item.artist) -> Matched as \(item.matchedSong?.title ?? "") (\(Int(item.matchConfidence * 100))%)")
                                        .font(.system(size: 12))
                                        .foregroundColor(HawkTheme.textSecondary)
                                }
                                Spacer()
                                Image(systemName: approvedAmbiguousTrackIDs.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(approvedAmbiguousTrackIDs.contains(item.id) ? .green : .secondary)
                            } }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if !result.missingTracks.isEmpty {
                    Section(header: Text("Retained as Metadata (\(result.missingTracks.count))").foregroundColor(HawkTheme.textSecondary)) {
                        ForEach(result.missingTracks) { item in
                            HStack {
                                Image(systemName: "minus.circle")
                                    .foregroundColor(.gray)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundColor(HawkTheme.textSecondary)
                                    Text(item.artist)
                                        .font(.system(size: 12))
                                        .foregroundColor(HawkTheme.textTertiary)
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)

            // Import CTA
            Button {
                commitImport(result: result)
            } label: {
                Text("Save to HAWK Library")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(HawkTheme.primaryAccent)
                    .cornerRadius(12)
            }
            .padding(.horizontal)
            .padding(.bottom, 12)
        }
    }

    @ViewBuilder
    private func badge(title: String, color: Color) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.18))
            .clipShape(Capsule())
    }

    // MARK: - Actions
    private func processURLInput() {
        guard !urlInput.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        isProcessing = true
        progressMessage = "Reading playlist metadata..."
        errorMessage = nil

        Task {
            do {
                let parsed = try await UniversalPlaylistImporter.fetchTracksFromURL(urlInput)
                progressMessage = "Matching \(parsed.tracks.count) tracks..."

                let result = await UniversalPlaylistImporter.matchAndImport(
                    tracks: parsed.tracks,
                    playlistTitle: parsed.title
                )

                self.editablePlaylistTitle = result.playlistTitle
                self.importResult = result
                self.isProcessing = false
            } catch {
                self.errorMessage = "Failed to import from URL: \(error.localizedDescription)"
                self.isProcessing = false
            }
        }
    }

    private func handleFilePicked(result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            isProcessing = true
            progressMessage = "Parsing file..."
            errorMessage = nil

            Task {
                do {
                    let data = try await Task.detached(priority: .userInitiated) {
                        guard url.startAccessingSecurityScopedResource() else {
                            throw HawkError.storageError("The selected file is no longer accessible")
                        }
                        defer { url.stopAccessingSecurityScopedResource() }
                        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        guard size <= UniversalPlaylistImporter.maxPayloadBytes else {
                            throw HawkError.storageError("Playlist files are limited to 5 MB")
                        }
                        let handle = try FileHandle(forReadingFrom: url)
                        defer { try? handle.close() }
                        let bytes = try handle.read(upToCount: UniversalPlaylistImporter.maxPayloadBytes + 1) ?? Data()
                        guard bytes.count <= UniversalPlaylistImporter.maxPayloadBytes else { throw HawkError.storageError("Playlist files are limited to 5 MB") }
                        return bytes
                    }.value
                    if let stringContent = String(data: data, encoding: .utf8), stringContent.contains("#EXTM3U") {
                        if UniversalPlaylistImporter.isHLSManifest(content: stringContent) {
                            self.errorMessage = "HLS stream manifests cannot be imported as audio playlists."
                            self.isProcessing = false
                            return
                        }
                        let parsed = UniversalPlaylistImporter.parseM3U(content: stringContent)
                        if parsed.tracks.isEmpty {
                            self.errorMessage = "No valid audio tracks found in M3U file."
                            self.isProcessing = false
                            return
                        }
                        progressMessage = "Matching \(parsed.tracks.count) tracks..."
                        let res = await UniversalPlaylistImporter.matchAndImport(tracks: parsed.tracks, playlistTitle: parsed.title)
                        self.editablePlaylistTitle = res.playlistTitle
                        self.importResult = res
                    } else if let jsonPlaylist = try? UniversalPlaylistImporter.parseJSON(data: data) {
                        let res = PlaylistImportResult(playlistTitle: jsonPlaylist.title, orderedTracks: jsonPlaylist.songs.enumerated().map { index, song in
                            ImportedTrackItem(id: index, title: song.title, artist: song.artist, duration: song.duration, matchedSong: song, matchConfidence: 1)
                        })
                        self.editablePlaylistTitle = res.playlistTitle
                        self.importResult = res
                    } else {
                        self.errorMessage = "Unsupported file content format."
                    }
                    self.isProcessing = false
                } catch {
                    self.errorMessage = "File read error: \(error.localizedDescription)"
                    self.isProcessing = false
                }
            }

        case .failure(let err):
            self.errorMessage = err.localizedDescription
        }
    }

    private func commitImport(result: PlaylistImportResult) {
        Task {
            // Preserve source order. Ambiguous matches require explicit approval;
            // unavailable entries remain visible metadata rather than disappearing.
            let finalSongs: [Song] = result.orderedTracks.compactMap { item in
                if item.matchConfidence >= TrackMatcher.confidenceThreshold { return item.matchedSong }
                if approvedAmbiguousTrackIDs.contains(item.id) { return item.matchedSong }
                if item.matchedSong == nil {
                    return Song(id: "import-metadata-\(item.id)-\(item.title)-\(item.artist)", title: item.title, artist: item.artist, duration: item.duration, sourceId: "import-metadata")
                }
                return nil
            }

            let title = editablePlaylistTitle.trimmingCharacters(in: .whitespaces).isEmpty
                ? result.playlistTitle : editablePlaylistTitle

            do {
                _ = try await PlaylistStore.shared.createPlaylist(title: title, initialSongs: finalSongs)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
