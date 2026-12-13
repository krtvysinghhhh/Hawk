import SwiftUI
import HawkCore
import HawkPlayback
import HawkSources
import HawkStats

/// Primary tab navigation and root interface for HAWK.
public struct MainTabView: View {
    @AppStorage("hawk_appearance_mode") private var appearanceModeRaw: String = AppearanceMode.system.rawValue
    @State private var coordinator = PlaybackCoordinator.shared
    @State private var selectedTab = 0

    private var activeColorScheme: ColorScheme? {
        (AppearanceMode(rawValue: appearanceModeRaw) ?? .system).colorScheme
    }

    public init() {
        HawkTheme.configureSystemAppearance()
    }

    @ViewBuilder private var miniPlayer: some View {
        if let song = coordinator.currentSong {
            MiniPlayerView(
                song: song,
                isPlaying: coordinator.isPlaying,
                isBuffering: coordinator.isBuffering,
                onPlayPause: { coordinator.togglePlayPause() },
                onNext: { coordinator.next() },
                onTap: {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                        coordinator.showNowPlaying = true
                    }
                }
            )
            .transition(.asymmetric(
                insertion: .move(edge: .bottom).combined(with: .opacity),
                removal: .move(edge: .bottom).combined(with: .opacity)
            ))
            .animation(.spring(response: 0.38, dampingFraction: 0.82), value: coordinator.currentSong?.id)
        }
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                HomeView().safeAreaInset(edge: .bottom, spacing: 0) { miniPlayer }
                    .tabItem {
                        Label("Home", systemImage: "house.fill")
                    }
                    .tag(0)

                ExploreView().safeAreaInset(edge: .bottom, spacing: 0) { miniPlayer }
                    .tabItem {
                        Label("Explore", systemImage: "safari.fill")
                    }
                    .tag(1)

                SearchView().safeAreaInset(edge: .bottom, spacing: 0) { miniPlayer }
                    .tabItem {
                        Label("Search", systemImage: "magnifyingglass")
                    }
                    .tag(2)

                LibraryView().safeAreaInset(edge: .bottom, spacing: 0) { miniPlayer }
                    .tabItem {
                        Label("Library", systemImage: "square.stack.fill")
                    }
                    .tag(3)
            }
            .accentColor(HawkTheme.primaryAccent)
        }
#if os(iOS)
        .fullScreenCover(isPresented: $coordinator.showNowPlaying) {
            if let song = coordinator.currentSong {
                NowPlayingView(
                    song: song,
                    isPlaying: coordinator.isPlaying,
                    currentTime: coordinator.currentTime,
                    duration: coordinator.duration,
                    onPlayPause: { coordinator.togglePlayPause() },
                    onNext: { coordinator.next() },
                    onPrevious: { coordinator.previous() },
                    onSeek: { newTime in coordinator.seek(to: newTime) },
                    onDismiss: {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            coordinator.showNowPlaying = false
                        }
                    }
                )
                .preferredColorScheme(activeColorScheme)
            }
        }
#else
        .sheet(isPresented: $coordinator.showNowPlaying) {
            if let song = coordinator.currentSong {
                NowPlayingView(
                    song: song,
                    isPlaying: coordinator.isPlaying,
                    currentTime: coordinator.currentTime,
                    duration: coordinator.duration,
                    onPlayPause: { coordinator.togglePlayPause() },
                    onNext: { coordinator.next() },
                    onPrevious: { coordinator.previous() },
                    onSeek: { newTime in coordinator.seek(to: newTime) },
                    onDismiss: { coordinator.showNowPlaying = false }
                )
                .preferredColorScheme(activeColorScheme)
            }
        }
#endif
        .preferredColorScheme(activeColorScheme)
        .alert("Playback Error", isPresented: Binding(get: { coordinator.errorMessage != nil }, set: { if !$0 { coordinator.errorMessage = nil } })) {
            Button("OK", role: .cancel) { coordinator.errorMessage = nil }
        } message: { Text(coordinator.errorMessage ?? "") }
    }
}

// MARK: - Live Home View
struct HomeView: View {
    @State private var trendingSongs: [Song] = []
    @State private var libraryArtists: [Song] = []
    @State private var homeAlbums: [String: AlbumsView.AlbumItem] = [:]
    @State private var madeForYouSongs: [Song] = []
    @State private var hawkRecommendations: [Song] = []
    @AppStorage("hawk_hidden_recommendations") private var hiddenRecommendations = ""
    @State private var personalized = false
    @State private var homeLoadID = UUID()
    @State private var jumpBackInSongs: [Song] = []
    @State private var topHits: [Song] = []
    @State private var featuredSong: Song?
    @State private var isLoading = true
    private var coordinator = PlaybackCoordinator.shared

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        default: return "Good evening"
        }
    }

    private let popularArtists: [(name: String, query: String, icon: String)] = [
        ("The Weeknd", "The Weeknd hits", "person.circle.fill"),
        ("Arijit Singh", "Arijit Singh romantic hits", "person.circle.fill"),
        ("Ed Sheeran", "Ed Sheeran hits", "person.circle.fill"),
        ("Taylor Swift", "Taylor Swift hits", "person.circle.fill"),
        ("Drake", "Drake hits", "person.circle.fill"),
        ("Billie Eilish", "Billie Eilish hits", "person.circle.fill")
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                HawkTheme.darkBackground.ignoresSafeArea()

                if isLoading && trendingSongs.isEmpty {
                    VStack(spacing: 16) {
                        ProgressView()
                            .tint(HawkTheme.primaryAccent)
                            .scaleEffect(1.2)
                        Text("Curating Your Music...")
                            .foregroundColor(HawkTheme.textSecondary)
                            .font(.subheadline)
                    }
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 28) {
                            // Top Dynamic Greeting Header & Official Brand Mark
                            HStack(alignment: .center) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(greeting)
                                        .font(.system(size: 32, weight: .bold))
                                        .foregroundColor(HawkTheme.textPrimary)
                                    Text("Handcrafted for you on HAWK")
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundColor(HawkTheme.textTertiary)
                                }
                                Spacer()
                                Image(systemName: "bird.fill")
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 40, height: 40)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .stroke(HawkTheme.dividerColor, lineWidth: 0.5)
                                    )
                                    .shadow(color: Color.black.opacity(0.2), radius: 4, x: 0, y: 2)
                            }
                            .padding(.horizontal, 20)
                            .padding(.top, 8)

                            // Editorial Featured Hero Card
                            if let hero = featuredSong {
                                Button {
                                    coordinator.play(song: hero)
                                } label: {
                                    FeaturedHeroView(song: hero)
                                }
                                .buttonStyle(.plain)
                                .hawkPressEffect()
                                .padding(.horizontal, 20)
                            }

                            // Section 1: Jump Back In / Favorites
                            if !jumpBackInSongs.isEmpty {
                                carouselSection(
                                    title: "Jump Back In",
                                    subtitle: "Pick up where you left off",
                                    songs: jumpBackInSongs
                                )
                            }

                            // Section 2: Made For You (1:1 Artwork Carousel)
                            if !madeForYouSongs.isEmpty {
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(personalized ? "Albums For You" : "Discover Albums")
                                        .font(.title2.bold())
                                        .padding(.horizontal, 20)
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        LazyHStack(spacing: 16) {
                                            ForEach(madeForYouSongs) { song in
                                                if let album = homeAlbums[albumKey(song)] {
                                                    NavigationLink {
                                                        AlbumDetailView(album: album)
                                                    } label: {
                                                        SongCardView(song: song, albumTitle: album.title)
                                                    }
                                                    .buttonStyle(.plain)
                                                }
                                            }
                                        }
                                        .padding(.horizontal, 20)
                                    }
                                }
                            }

                            if !hawkRecommendations.isEmpty {
                                VStack(alignment: .leading, spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("HAWK Recommendations")
                                            .font(.title2.bold())
                                        Text("On-device picks from your HAWK listening")
                                            .font(.system(size: 13))
                                            .foregroundColor(HawkTheme.textTertiary)
                                    }
                                    .padding(.horizontal, 20)
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        LazyHStack(spacing: 16) {
                                            ForEach(hawkRecommendations) { song in
                                                Button { coordinator.play(song: song, context: hawkRecommendations) } label: {
                                                    SongCardView(song: song)
                                                }
                                                .buttonStyle(.plain)
                                                .contextMenu {
                                                    Button("Hide recommendation", systemImage: "eye.slash") {
                                                        hideRecommendation(song)
                                                    }
                                                }
                                            }
                                        }
                                        .padding(.horizontal, 20)
                                    }
                                }
                            }

                            // Section 3: Popular Artists (Circular Avatars)
                            VStack(alignment: .leading, spacing: 14) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(libraryArtists.isEmpty ? "Explore Artists" : "Artists From Your Library")
                                        .font(.system(size: 22, weight: .bold))
                                        .foregroundColor(HawkTheme.textPrimary)
                                    Text(libraryArtists.isEmpty ? "Find tracks by these artists" : "Browse tracks by artists you listen to")
                                        .font(.system(size: 13))
                                        .foregroundColor(HawkTheme.textTertiary)
                                }
                                .padding(.horizontal, 20)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 18) {
                                        ForEach(homeArtists, id: \.name) { artist in
                                            NavigationLink {
                                                GenreDetailView(title: artist.name, searchQuery: artist.query, accentColor: HawkTheme.primaryAccent)
                                            } label: {
                                                VStack(spacing: 8) {
                                                    AsyncImage(url: artist.artwork) { phase in
                                                        if let image = phase.image {
                                                            image.resizable().scaledToFill()
                                                        } else {
                                                            Circle().fill(HawkTheme.cardBackground)
                                                                .overlay(Image(systemName: "music.mic").font(.title2))
                                                        }
                                                    }
                                                    .frame(width: 80, height: 80)
                                                    .clipShape(Circle())

                                                    Text(artist.name)
                                                        .font(.system(size: 12, weight: .semibold))
                                                        .foregroundColor(HawkTheme.textPrimary)
                                                        .lineLimit(1)
                                                }
                                                .frame(width: 88)
                                            }
                                            .buttonStyle(.plain)
                                            .hawkPressEffect()
                                        }
                                    }
                                    .padding(.horizontal, 20)
                                }
                            }

                            // Section 4: Global Hits & Trending
                            if !trendingSongs.isEmpty {
                                carouselSection(
                                    title: "Trending Worldwide",
                                    subtitle: "Browse popular picks",
                                    songs: trendingSongs
                                )
                            }

                            // Section 5: Top Charts List
                            if !topHits.isEmpty {
                                VStack(alignment: .leading, spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Top Charts")
                                            .font(.system(size: 22, weight: .bold))
                                            .foregroundColor(HawkTheme.textPrimary)
                                        Text("Explore more tracks")
                                            .font(.system(size: 13))
                                            .foregroundColor(HawkTheme.textTertiary)
                                    }
                                    .padding(.horizontal, 20)

                                    LazyVStack(spacing: 6) {
                                        ForEach(topHits.prefix(10)) { song in
                                            Button {
                                                coordinator.play(song: song, context: topHits)
                                            } label: {
                                                SongRowView(song: song)
                                                    .padding(.horizontal, 20)
                                                    .padding(.vertical, 4)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.top, 12)
                        .padding(.bottom, 16)
                    }
                    .refreshable {
                        await loadHomeData()
                    }
                }
            }
            .navigationTitle("")
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
            .task {
                if trendingSongs.isEmpty {
                    await loadHomeData()
                }
            }
        }
    }

    @ViewBuilder
    private func carouselSection(title: String, subtitle: String, songs: [Song]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(HawkTheme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundColor(HawkTheme.textTertiary)
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(songs) { song in
                        Button {
                            coordinator.play(song: song, context: songs)
                        } label: {
                            SongCardView(song: song)
                        }
                        .buttonStyle(.plain)
                        .hawkPressEffect()
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private var homeArtists: [(name: String, query: String, artwork: URL?)] {
        if libraryArtists.isEmpty {
            return popularArtists.map { ($0.name, $0.query, nil) }
        }
        return libraryArtists.map { ($0.artist, $0.artist, $0.artworkURL) }
    }

    private func albumKey(_ song: Song) -> String {
        if let id = song.albumId, !id.isEmpty { return (song.sourceId ?? "") + "|" + id }
        return "\(song.artist)|\(song.albumTitle ?? "")".lowercased()
    }

    private func loadHomeData() async {
        let loadID = UUID()
        homeLoadID = loadID

        // Load favorites from local PlaylistStore
        let favs = await PlaylistStore.shared.getFavorites().songs

        async let saavnTrending = (try? JioSaavnSource().search(query: "Top Hits 2026")) ?? []
        async let ytTrending = (try? YouTubeSource().search(query: "Top Global Hits")) ?? []
        async let popMix = (try? JioSaavnSource().search(query: "Global Pop Hits")) ?? []

        let history = await ListeningStatsRecorder.shared.getRecentlyPlayed()
        let saved = await PlaylistStore.shared.getAllPlaylists().flatMap(\.songs)
        guard !Task.isCancelled, homeLoadID == loadID else { return }
        var artists = Set<String>()
        libraryArtists = Array((history + favs + saved).lazy.filter {
            let name = $0.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !name.isEmpty && name != "unknown artist" && artists.insert(name).inserted
        }.prefix(12))
        let albums = TrackDeduplicator.deduplicate(history + favs + saved).filter { $0.albumTitle?.isEmpty == false && !$0.isVideo }
        personalized = !albums.isEmpty
        if personalized {
            setAlbums(albums)
        } else {
            homeAlbums = [:]
            madeForYouSongs = []
        }
        jumpBackInSongs = Array(history.prefix(12))
        let hidden = Set(hiddenRecommendations.split(separator: "\n").map(String.init))
        let localSaved = saved.filter { ($0.sourceId ?? "local") == "local" }
        let nativeSignals = history + favs + localSaved
        let groupedSignals = Dictionary(grouping: nativeSignals, by: \.canonicalKey)
        hawkRecommendations = HawkRecommendationEngine.rank(groupedSignals.compactMap { key, songs in
            guard let song = songs.first else { return nil }
            return HawkRecommendationSignal(song: song, playCount: songs.count, isHidden: hidden.contains(key))
        }, limit: 12)
        isLoading = false

        let (saavn, yt, pop) = await (saavnTrending, ytTrending, popMix)
        guard !Task.isCancelled, homeLoadID == loadID else { return }
        let discovery = TrackDeduplicator.deduplicate(saavn + pop + yt).filter { !$0.isVideo }
        if !personalized {
            setAlbums(discovery.filter { $0.albumTitle?.isEmpty == false })
        }
        featuredSong = discovery.first
        let shown = Set((jumpBackInSongs + madeForYouSongs + Array(discovery.prefix(1))).map(\.canonicalKey))
        let remaining = discovery.filter { !shown.contains($0.canonicalKey) }
        trendingSongs = Array(remaining.prefix(12))
        topHits = Array(remaining.dropFirst(12).prefix(20))
    }

    private func setAlbums(_ candidates: [Song]) {
        let grouped = Dictionary(grouping: candidates, by: albumKey)
        homeAlbums = grouped.compactMapValues { tracks in
            guard let first = tracks.first, let title = first.albumTitle else { return nil }
            return AlbumsView.AlbumItem(title: title, artist: first.artist, artworkURL: first.artworkURL, tracks: tracks)
        }
        var albumKeys = Set<String>()
        madeForYouSongs = Array(candidates.filter { albumKeys.insert(albumKey($0)).inserted }.prefix(12))
    }

    private func hideRecommendation(_ song: Song) {
        var hidden = Set(hiddenRecommendations.split(separator: "\n").map(String.init))
        hidden.insert(song.canonicalKey)
        hiddenRecommendations = hidden.sorted().joined(separator: "\n")
        hawkRecommendations.removeAll { $0.canonicalKey == song.canonicalKey }
    }
}

/// Editorial Featured Hero banner at the top of the Home view.
struct FeaturedHeroView: View {
    let song: Song

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // Background Artwork
            AsyncImage(url: song.artworkURL) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                default:
                    Rectangle()
                        .fill(HawkTheme.cardBackground)
                }
            }
            .frame(height: 220)
            .clipped()

            // Dark gradient scrim for legibility
            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.4), Color.black.opacity(0.85)],
                startPoint: .top,
                endPoint: .bottom
            )

            // Content overlay
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("FEATURED TRACK")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundColor(HawkTheme.primaryAccent)
                        .tracking(1.2)

                    Text(song.title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    Text(song.artist)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white.opacity(0.8))
                        .lineLimit(1)
                }

                Spacer()

                // Floating Liquid Glass Play Button
                ZStack {
                    Circle()
                        .fill(HawkTheme.primaryAccent)
                        .frame(width: 48, height: 48)
                        .shadow(color: HawkTheme.primaryAccent.opacity(0.5), radius: 8, y: 4)

                    Image(systemName: "play.fill")
                        .font(.system(size: 20))
                        .foregroundColor(.white)
                        .offset(x: 1.5)
                }
            }
            .padding(18)
        }
        .frame(height: 220)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 14, y: 7)
    }
}

// MARK: - Live Explore View
struct ExploreView: View {
    private let genres = [
        ("Pop Hits", "music.note", "Pop Hits", Color.purple),
        ("Hip-Hop & Rap", "flame.fill", "Hip Hop Hits", Color.orange),
        ("Rock & Metal", "guitars.fill", "Rock Hits", Color.red),
        ("Chill & Lo-Fi", "cup.and.saucer.fill", "Lofi Beats Chill", Color.blue),
        ("Bollywood & Punjabi", "sparkles", "Bollywood Hits", Color.pink),
        ("Electronic / Dance", "bolt.fill", "EDM Dance Hits", Color.cyan),
        ("Acoustic / Indie", "leaf.fill", "Indie Folk Acoustic", Color.green),
        ("R&B / Soul", "heart.fill", "RnB Hits", Color.indigo)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                HawkTheme.darkBackground.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Browse Categories")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(HawkTheme.textPrimary)
                            .padding(.horizontal)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                            ForEach(genres, id: \.0) { genre in
                                NavigationLink(destination: GenreDetailView(title: genre.0, searchQuery: genre.2, accentColor: genre.3)) {
                                    ZStack(alignment: .bottomLeading) {
                                        LinearGradient(
                                            colors: [genre.3.opacity(0.8), genre.3.opacity(0.4)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                        .frame(height: 100)
                                        .cornerRadius(12)

                                        HStack {
                                            VStack(alignment: .leading) {
                                                Spacer()
                                                Text(genre.0)
                                                    .multilineTextAlignment(.leading)
                                                    .font(.system(size: 16, weight: .bold))
                                                    .foregroundColor(.white)
                                                    .padding(12)
                                            }
                                            Spacer()
                                            Image(systemName: genre.1)
                                                .font(.system(size: 28))
                                                .foregroundColor(.white.opacity(0.35))
                                                .padding(12)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 16)
                    }
                    .padding(.top, 16)
                }
            }
            .navigationTitle("Explore")
        }
    }
}

// MARK: - Genre Detail View
struct GenreDetailView: View {
    let title: String
    let searchQuery: String
    let accentColor: Color

    @State private var songs: [Song] = []
    @State private var isLoading = true
    private var coordinator = PlaybackCoordinator.shared

    init(title: String, searchQuery: String, accentColor: Color) {
        self.title = title
        self.searchQuery = searchQuery
        self.accentColor = accentColor
    }

    var body: some View {
        ZStack {
            HawkTheme.darkBackground.ignoresSafeArea()
            if isLoading {
                ProgressView()
                    .tint(accentColor)
            } else {
                List(songs) { song in
                    Button {
                        coordinator.play(song: song, context: songs)
                    } label: {
                        SongRowView(song: song)
                    }
                    .buttonStyle(.plain)
                }
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle(title)
        .task {
            async let saavn = (try? JioSaavnSource().search(query: searchQuery)) ?? []
            async let yt = (try? YouTubeSource().search(query: searchQuery)) ?? []
            let (r1, r2) = await (saavn, yt)
            self.songs = TrackDeduplicator.deduplicate(r1 + r2)
            self.isLoading = false
        }
    }
}

// MARK: - Live Search View
struct SearchView: View {
    @State private var searchTask: Task<Void, Never>?
    @State private var query = ""
    @AppStorage("hawk_recent_searches") private var recentSearches = ""
    @State private var searchError: String?
    @State private var partialSearch = false
    @State private var selectedSource = 0 // 0: All, 1: YouTube, 2: JioSaavn
    @State private var results: [Song] = []
    @State private var localResults: [Song] = []
    @State private var isSearching = false
    @State private var requestGeneration: UInt64 = 0
    private var coordinator = PlaybackCoordinator.shared

    var body: some View {
        NavigationStack {
            ZStack {
                HawkTheme.darkBackground.ignoresSafeArea()
                VStack(spacing: 0) {
                    Picker("Source", selection: $selectedSource) {
                        Text("All").tag(0)
                        Text("YouTube Music").tag(1)
                        Text("JioSaavn").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                    .onChange(of: selectedSource) { _, _ in
                        triggerSearch(for: query)
                    }

                    if isSearching {
                        Spacer()
                        ProgressView()
                            .tint(HawkTheme.primaryAccent)
                            .scaleEffect(1.2)
                        Text("Searching...")
                            .font(.caption)
                            .foregroundColor(HawkTheme.textSecondary)
                            .padding(.top, 8)
                        Spacer()
                    } else if results.isEmpty && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Spacer()
                        VStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 40))
                                .foregroundColor(HawkTheme.textTertiary)
                            Text(searchError ?? "No tracks found for '\(query)'")
                                .font(.subheadline)
                                .foregroundColor(HawkTheme.textSecondary)
                        }
                        Spacer()
                    } else if results.isEmpty {
                        List {
                            if !recentSearches.isEmpty {
                                Section("Recent Searches") {
                                    ForEach(recentSearches.split(separator: "\n").map(String.init), id: \.self) { term in
                                        Button { query = term } label: { Label(term, systemImage: "clock") }
                                    }
                                }
                            }
                            Section("Browse Music") {
                                ForEach(["Pop Hits", "Hip-Hop", "Rock", "Chill & Lo-Fi", "Bollywood", "Electronic"], id: \.self) { genre in
                                    Button { query = genre } label: { Label(genre, systemImage: "music.note") }
                                }
                            }
                        }
                        .scrollContentBackground(.hidden)
                    } else {
                        List {
                            if partialSearch {
                                Label("One music service is unavailable", systemImage: "exclamationmark.circle")
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(results) { song in
                                Button {
                                    coordinator.play(song: song, context: results)
                                } label: {
                                    SongRowView(song: song)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button {
                                        Task {
                                            _ = try? await PlaylistStore.shared.toggleFavorite(song: song)
                                        }
                                    } label: {
                                        Label("Add to Favorites", systemImage: "heart")
                                    }
                                    Button {
                                        coordinator.play(song: song, context: results)
                                    } label: {
                                        Label("Play Immediately", systemImage: "play")
                                    }
                                    Button {
                                        Task {
                                            do { try await DownloadManager.shared.download(song: song) }
                                            catch { coordinator.errorMessage = error.localizedDescription }
                                        }
                                    } label: { Label("Download for Offline", systemImage: "arrow.down.circle") }
                                }
                            }
                        }
                        .scrollContentBackground(.hidden)
                        .padding(.bottom, 16)
                    }
                }
            }
            .navigationTitle("Search")
            .searchable(text: $query, prompt: "Search tracks by song, artist, or album")
            .onSubmit(of: .search) {
                let term = query.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
                guard !term.isEmpty else { return }
                let previous = recentSearches.split(separator: "\n").map(String.init).filter { $0.caseInsensitiveCompare(term) != .orderedSame }
                recentSearches = ([term] + previous).prefix(8).joined(separator: "\n")
            }
            .onChange(of: query) { _, newQuery in
                triggerSearch(for: newQuery)
            }
        }
    }

    private func triggerSearch(for text: String) {
        searchTask?.cancel()
        requestGeneration &+= 1
        let requestID = requestGeneration
        let requestedSource = selectedSource
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        searchError = nil
        partialSearch = false
        guard !clean.isEmpty else {
            results = []
            isSearching = false
            return
        }

        isSearching = results.isEmpty
        searchTask = Task {
            let library = requestedSource == 0 ? await LibraryAggregator.shared.allLibrarySongs() : []
            let offlineMatches = library.filter {
                $0.title.localizedStandardContains(clean) ||
                $0.artist.localizedStandardContains(clean) ||
                ($0.albumTitle?.localizedStandardContains(clean) == true)
            }
            guard !Task.isCancelled, requestID == requestGeneration, requestedSource == selectedSource,
                  clean == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            localResults = offlineMatches
            results = offlineMatches
            isSearching = false

            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard requestID == requestGeneration, clean == self.query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }

            let responses: [(provider: String, result: Result<[Song], Error>)]
            switch requestedSource {
            case 1:
                responses = [("YouTube Music", await fetchSearch(clean, youtube: true))]
            case 2:
                responses = [("JioSaavn", await fetchSearch(clean, youtube: false))]
            default:
                async let saavn = fetchSearch(clean, youtube: false)
                async let youtube = fetchSearch(clean, youtube: true)
                responses = await [("JioSaavn", saavn), ("YouTube Music", youtube)]
            }

            guard !Task.isCancelled, requestID == requestGeneration, requestedSource == selectedSource,
                  clean == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            let typedResponses = responses.map { response -> ProviderSearchResponse in
                switch response.result {
                case .success(let songs): return .success(providerName: response.provider, songs: songs)
                case .failure(let error): return .failed(providerName: response.provider, error: error)
                }
            }
            let summary = ProviderSearchSummary.merge(localSongs: localResults, responses: typedResponses)
            results = summary.songs
            let failures = summary.failures
            partialSearch = !failures.isEmpty && !results.isEmpty
            if results.isEmpty, let failure = failures.first {
                searchError = failures.count == 1
                    ? failure.userMessage
                    : ProviderSearchFailureKind.classifyCombined(failures.map(\.kind)).userMessage
            }
            self.isSearching = false
        }
    }

    private func fetchSearch(_ query: String, youtube: Bool) async -> Result<[Song], Error> {
        do {
            if youtube { return .success(try await YouTubeSource().search(query: query)) }
            return .success(try await JioSaavnSource().search(query: query))
        } catch {
            return .failure(error)
        }
    }

}

// MARK: - Song Card Component (1:1 Square Artwork)
struct SongCardView: View {
    let song: Song
    var albumTitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                if let url = song.artworkURL {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        default:
                            cardPlaceholder
                        }
                    }
                    .frame(width: 160, height: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
                    )
                    .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
                } else {
                    cardPlaceholder
                }

                // Mini Liquid Glass Play Accent
                ZStack {
                    Circle()
                        .fill(HawkTheme.primaryAccent)
                        .frame(width: 34, height: 34)
                        .shadow(color: .black.opacity(0.4), radius: 4, y: 2)

                    Image(systemName: albumTitle == nil ? "play.fill" : "square.stack")
                        .font(.system(size: 14))
                        .foregroundColor(.white)
                        .offset(x: 1)
                }
                .padding(10)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(albumTitle ?? song.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(HawkTheme.textPrimary)
                    .lineLimit(1)

                Text(song.artist)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundColor(HawkTheme.textTertiary)
                    .lineLimit(1)
            }
        }
        .frame(width: 160)
    }

    private var cardPlaceholder: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [HawkTheme.cardBackground, HawkTheme.cardBackground.opacity(0.6)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: 160, height: 160)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8)
            )
            .overlay(
                Image(systemName: "music.note")
                    .font(.system(size: 38))
                    .foregroundColor(.white.opacity(0.25))
            )
            .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
    }
}

// MARK: - Library Hub View
struct LibraryView: View {
    @State private var recentLibrarySongs: [Song] = []
    private var coordinator = PlaybackCoordinator.shared

    private let librarySections: [(title: String, icon: String, color: Color, destination: AnyView)] = [
        ("Liked Songs", "heart.fill", HawkTheme.primaryAccent, AnyView(FavoritesView())),
        ("Connected Libraries", "link", HawkTheme.primaryAccent, AnyView(ConnectedLibrariesSettingsView())),
        ("Playlists", "music.note.list", HawkTheme.primaryAccent, AnyView(PlaylistsView())),
        ("Albums", "square.stack", HawkTheme.secondaryAccent, AnyView(AlbumsView())),
        ("Artists", "music.mic", HawkTheme.secondaryAccent, AnyView(ArtistsView())),
        ("Recently Added", "clock.fill", HawkTheme.secondaryAccent, AnyView(RecentlyAddedView())),
        ("Recently Played", "play.circle.fill", HawkTheme.primaryAccent, AnyView(RecentlyPlayedView())),
        ("All Songs", "music.note", HawkTheme.secondaryAccent, AnyView(AllSongsView())),
        ("Downloaded", "arrow.down.circle.fill", HawkTheme.primaryAccent, AnyView(DownloadsView())),
        ("Local Files", "folder.fill", HawkTheme.secondaryAccent, AnyView(LocalFilesView()))
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                HawkTheme.darkBackground.ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        // Section: Navigation List
                        VStack(spacing: 1) {
                            ForEach(librarySections, id: \.title) { sec in
                                NavigationLink(destination: sec.destination) {
                                    HStack(spacing: 14) {
                                        Image(systemName: sec.icon)
                                            .font(.system(size: 18, weight: .semibold))
                                            .foregroundColor(HawkTheme.textPrimary)
                                            .frame(width: 28, height: 28)

                                        Text(sec.title)
                                            .font(.system(size: 17, weight: .regular))
                                            .foregroundColor(HawkTheme.textPrimary)

                                        Spacer()

                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundColor(HawkTheme.textTertiary)
                                    }
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 12)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if sec.title != librarySections.last?.title {
                                    Divider()
                                        .background(Color.white.opacity(0.08))
                                        .padding(.leading, 62)
                                }
                            }
                        }
                        .background(HawkTheme.cardBackground)
                        .cornerRadius(16)
                        .padding(.horizontal, 16)
                        .padding(.top, 4)

                        // Section: Recently Added 1:1 Artwork Carousel
                        if !recentLibrarySongs.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("Recently Added")
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundColor(HawkTheme.textPrimary)
                                    .padding(.horizontal, 20)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 16) {
                                        ForEach(recentLibrarySongs.prefix(10)) { song in
                                            Button {
                                                coordinator.play(song: song, context: recentLibrarySongs)
                                            } label: {
                                                SongCardView(song: song)
                                            }
                                            .buttonStyle(.plain)
                                            .hawkPressEffect()
                                        }
                                    }
                                    .padding(.horizontal, 20)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 16)
                }
            }
            .navigationTitle("Library")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink(destination: SettingsView()) {
                        Image(systemName: "gearshape.fill")
                            .foregroundColor(HawkTheme.primaryAccent)
                    }
                    .accessibilityLabel("Settings")
                    .accessibilityIdentifier("library.settings")
                }
            }
            .task {
                let all = await LibraryAggregator.shared.allLibrarySongs()
                self.recentLibrarySongs = all.sorted { ($0.dateAdded ?? .distantPast) > ($1.dateAdded ?? .distantPast) }
            }
        }
    }
}
