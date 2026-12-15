import SwiftUI

// MARK: - Library root

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var recent: [Album] = []
    @State private var savedAlbums: [Album] = []

    private let rows: [(String, String, Route)] = [
        ("Playlists", "music.note.list", .playlists),
        ("Artists", "music.mic", .artists),
        ("Albums", "square.stack", .albums(title: "Albums", type: "alphabeticalByName")),
        ("Songs", "music.note", .songs),
        ("Genres", "guitars", .genres),
        ("Downloaded", "arrow.down.circle", .downloads),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                NavigationLink {
                    SearchView(inLibrary: true)
                } label: {
                    Label("Search Library", systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                }
                .padding(.horizontal)
                .padding(.bottom, 16)

                NavigationLink(value: Route.loved) {
                    Label("Favourites", systemImage: "star.fill").padding(.horizontal).padding(.vertical, 10)
                }
                ForEach(model.pinnedPlaylistIDs, id: \.self) { id in
                    if let name = model.playlists.first(where: { $0.id == id })?.name
                        ?? model.downloads.playlistIndex.playlists[id]?.name {
                        NavigationLink(value: Route.playlist(id)) {
                            Label(name, systemImage: "pin.fill").padding(.horizontal).padding(.vertical, 10)
                        }
                        .contextMenu {
                            Button("Unpin", systemImage: "pin.slash") { model.togglePlaylistPin(id) }
                        }
                    }
                }
                AlbumShelf(title: "Favourite Albums", albums: savedAlbums, route: .loved)
                    .padding(.vertical, savedAlbums.isEmpty ? 0 : 12)
                ForEach(rows, id: \.0) { row in
                    NavigationLink(value: row.2) {
                        HStack(spacing: 14) {
                            Image(systemName: row.1).font(.title3).foregroundStyle(.tint).frame(width: 30)
                            Text(row.0).font(.title3).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.subheadline.bold()).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal)
                    Divider().padding(.leading, 60)
                }
                Text("Recently Added")
                    .font(.title2.bold())
                    .padding(.horizontal)
                    .padding(.top, 28)
                    .padding(.bottom, 12)
                AlbumGrid(albums: recent)
            }
            .padding(.bottom)
        }
        .navigationTitle("Library")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { router.showSettings = true } label: { Image(systemName: "person.crop.circle") }
            }
        }
        .refreshable { recent = (try? await model.client?.albumList("newest", size: 30)) ?? recent }
        .task { if recent.isEmpty { recent = (try? await model.client?.albumList("newest", size: 30)) ?? [] } }
        .task(id: model.loved) {
            if let favourites = try? await model.client?.starred(), !Task.isCancelled {
                savedAlbums = favourites.album ?? []
            }
        }
    }
}

// MARK: - Albums (paged, sortable)

struct AlbumGridView: View {
    let title: String
    let type: String
    @Environment(AppModel.self) private var model
    @AppStorage("library.albums.layout") private var layout = LibraryLayout.grid
    @State private var albums: [Album] = []
    @State private var sort: String?
    @State private var done = false
    @State private var loadingRequest: UUID?
    private var loading: Bool { loadingRequest != nil }
    @State private var failed = false

    private var currentType: String { sort ?? type }
    private var showsViewOptions: Bool { type == "alphabeticalByName" || type == "alphabeticalByArtist" }

    var body: some View {
        ScrollView {
            if failed && albums.isEmpty {
                if showsViewOptions {
                    let local = model.downloads.albums.compactMap { collection -> Album? in
                        guard let track = collection.tracks.first, let id = track.albumId else { return nil }
                        return Album(id: id, name: track.album ?? "Unknown Album", artist: track.artist, coverArt: track.coverArt)
                    }
                    AlbumShelf(title: "Downloaded Albums", albums: local).padding(.vertical)
                }
                ContentUnavailableView {
                    Label("Server Albums Unavailable", systemImage: "exclamationmark.circle")
                } actions: {
                    Button("Retry") { Task { await loadMore() } }
                }
            }
            if showsViewOptions && layout == .list {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(albums) { album in
                        AlbumCard(album: album, listRow: true)
                            .padding(.vertical, 6)
                            .onAppear {
                                if album.id == albums.last?.id { Task { await loadMore() } }
                            }
                        Divider().padding(.leading, 60)
                    }
                }
                .padding(.horizontal)
            } else {
                AlbumGrid(albums: albums) { Task { await loadMore() } }
                    .padding(.vertical)
            }
            if loading { ProgressView().padding() }
        }
        .navigationTitle(title)
        .toolbar {
            if showsViewOptions {
                LibraryLayoutMenu(layout: $layout)
                Menu {
                    Picker("Sort", selection: Binding(get: { currentType }, set: { sort = $0 })) {
                        Text("Title").tag("alphabeticalByName")
                        Text("Artist").tag("alphabeticalByArtist")
                        Text("Recently Added").tag("newest")
                        Text("Recently Played").tag("recent")
                        Text("Most Played").tag("frequent")
                    }
                } label: { Image(systemName: "arrow.up.arrow.down") }
            }
        }
        .task(id: [currentType, String(model.libraryRevision)]) {
            albums = []
            done = false
            loadingRequest = nil
            await loadMore()
        }
    }

    private func loadMore() async {
        guard !loading, !done, let client = model.client else { return }
        let request = UUID()
        loadingRequest = request
        defer { if loadingRequest == request { loadingRequest = nil } }
        failed = false
        let requestedType = currentType
        guard let page = try? await client.albumList(requestedType, size: 60, offset: albums.count) else {
            if !Task.isCancelled, loadingRequest == request { failed = true }
            return
        }
        guard !Task.isCancelled, loadingRequest == request else { return }
        if page.count < 60 || type == "random" { done = true }
        let existing = Set(albums.map(\.id))
        albums += page.filter { !existing.contains($0.id) }
    }
}

// MARK: - Artists

struct ArtistsListView: View {
    @Environment(AppModel.self) private var model
    @State private var index: [ArtistIndexEntry] = []
    @State private var filter = ""
    @State private var failed = false
    @State private var loaded = false

    @AppStorage("library.artists.layout") private var layout = LibraryLayout.list

    private var filteredIndex: [ArtistIndexEntry] {
        index.compactMap { section in
            let artists = (section.artist ?? []).filter {
                filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter)
            }
            return artists.isEmpty ? nil : ArtistIndexEntry(name: section.name, artist: artists)
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            Group {
                if layout == .grid {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110, maximum: 170), spacing: 14, alignment: .top)], spacing: 18) {
                            ForEach(filteredIndex, id: \.name) { section in
                                ForEach(Array((section.artist ?? []).enumerated()), id: \.element.id) { offset, artist in
                                    GeometryReader { geometry in
                                        ArtistCard(artist: artist, width: geometry.size.width)
                                    }
                                    .aspectRatio(0.78, contentMode: .fit)
                                    .id(offset == 0 ? section.name : artist.id)
                                }
                            }
                        }
                        .padding()
                        .padding(.trailing, 14)
                    }
                } else {
                    List {
                        ForEach(filteredIndex, id: \.name) { section in
                            Section(section.name) {
                                ForEach(section.artist ?? []) { artist in
                                    NavigationLink(value: Route.artist(artist.id)) {
                                        HStack(spacing: 12) {
                                            Artwork(id: artist.artworkID, size: 120, circle: true)
                                                .frame(width: 48, height: 48)
                                            Text(artist.name)
                                        }
                                    }
                                }
                            }
                            .id(section.name)
                        }
                    }
                    .listStyle(.plain)
                    .contentMargins(.trailing, 14, for: .scrollContent)
                }
            }
            .overlay(alignment: .trailing) {
                if filter.isEmpty, filteredIndex.count > 6 {
                    LetterIndexBar(letters: filteredIndex.map(\.name)) { letter in
                        proxy.scrollTo(letter, anchor: .top)
                    }
                }
            }
        }
        .searchable(text: $filter, placement: .navigationBarDrawer, prompt: "Find in Artists")
        .navigationTitle("Artists")
        .toolbar { LibraryLayoutMenu(layout: $layout) }
        .overlay {
            if failed && index.isEmpty {
                ContentUnavailableView {
                    Label("Couldn\u{2019}t Load Artists", systemImage: "exclamationmark.circle")
                } description: {
                    Text("Check your connection and server.")
                } actions: {
                    Button("Retry") { Task { await load() } }
                }
            } else if !loaded && index.isEmpty {
                ProgressView()
            } else if loaded && index.isEmpty {
                ContentUnavailableView("No Artists", systemImage: "music.mic")
            }
        }
        .task(id: model.libraryRevision) { await load() }
    }

    private func load() async {
        failed = false
        do {
            let updated = try await model.client?.artists() ?? []
            if !Task.isCancelled { index = updated; loaded = true }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

struct SongsListView: View {
    @Environment(AppModel.self) private var model
    @State private var songs: [Song] = []
    @State private var done = false
    @State private var loading = false

    var body: some View {
        List {
            PlayShuffleButtons(play: { model.playFromLibrary(songs) }, shuffle: { model.playFromLibrary(songs, shuffled: true) })
                .listRowSeparator(.hidden)
            ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                SongRow(song: song) { model.playFromLibrary(songs, startAt: i) }
                    .onAppear { if i == songs.count - 1 { Task { await loadMore() } } }
            }
            if loading { ProgressView().frame(maxWidth: .infinity) }
        }
        .listStyle(.plain)
        .navigationTitle("Songs")
        .task { if songs.isEmpty { await loadMore() } }
    }

    private func loadMore() async {
        guard !loading, !done, let client = model.client else { return }
        loading = true
        defer { loading = false }
        let page = (try? await client.search("", artists: 0, albums: 0, songs: 200, songOffset: songs.count).song) ?? []
        if page.count < 200 { done = true }
        songs += page
    }
}

// MARK: - Genres

struct GenresView: View {
    @Environment(AppModel.self) private var model
    @State private var genres: [Genre] = []
    @State private var failed = false

    var body: some View {
        List(genres) { genre in
            NavigationLink(value: Route.genre(genre.value)) {
                HStack {
                    Text(genre.value)
                    Spacer()
                    Text("\(genre.albumCount ?? 0) albums").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Genres")
        .overlay {
            if failed && genres.isEmpty {
                ContentUnavailableView {
                    Label("Couldn\u{2019}t Load Genres", systemImage: "exclamationmark.circle")
                } actions: {
                    Button("Retry") { Task { await load() } }
                }
            }
        }
        .task { if genres.isEmpty { await load() } }
    }
}

extension GenresView {
    fileprivate func load() async {
        failed = false
        do { genres = try await model.client?.genres() ?? [] } catch { if !Task.isCancelled { failed = true } }
    }
}

// MARK: - Playlists

struct PlaylistsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("library.playlists.layout") private var layout = LibraryLayout.list
    @State private var newName = ""
    @State private var showNew = false
    @State private var creating = false
    @State private var createError: String?

    var body: some View {
        Group {
            if layout == .grid {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Button { if !creating { showNew = true } } label: {
                            Label("New Playlist…", systemImage: "plus")
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 135, maximum: 240), spacing: 14, alignment: .top)], spacing: 18) {
                            ForEach(model.browsablePlaylists) { playlist in
                                NavigationLink(value: Route.playlist(playlist.id)) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Artwork(id: playlist.coverArt, size: 400)
                                        playlistTitle(playlist)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding()
                }
            } else {
                List {
                    Button { if !creating { showNew = true } } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "plus")
                                .font(.title2)
                                .frame(width: 56, height: 56)
                                .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 6))
                            Text("New Playlist…").foregroundStyle(.tint)
                        }
                    }
                    ForEach(model.browsablePlaylists) { playlist in
                        NavigationLink(value: Route.playlist(playlist.id)) {
                            HStack(spacing: 12) {
                                Artwork(id: playlist.coverArt, size: 160, corner: 6).frame(width: 56, height: 56)
                                playlistTitle(playlist)
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Playlists")
        .toolbar { LibraryLayoutMenu(layout: $layout) }
        .refreshable { await model.refreshPlaylists() }
        .task { await model.refreshPlaylists() }
        .alert("New Playlist", isPresented: $showNew) {
            TextField("Playlist Name", text: $newName)
            Button("Cancel", role: .cancel) { newName = "" }
            Button("Create") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, !creating, let client = model.client else { return }
                creating = true
                Task {
                    defer { creating = false }
                    do {
                        try await client.createPlaylist(name: name, songIds: [])
                        newName = ""
                        await model.refreshPlaylists()
                    } catch {
                        createError = error.localizedDescription
                    }
                }
            }
        }
        .alert("Couldn’t Create Playlist", isPresented: Binding(
            get: { createError != nil }, set: { if !$0 { createError = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(createError ?? "") }
    }

    private func playlistTitle(_ playlist: Playlist) -> some View {
        LibraryItemTitle(title: playlist.name, subtitle: "\(playlist.songCount ?? 0) songs")
    }
}

struct PlaylistPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var showNew = false
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        let songs = router.playlistPickerSongs ?? []
        NavigationStack {
            List {
                Button { showNew = true } label: { Label("New Playlist…", systemImage: "plus") }
                ForEach(model.playlists) { playlist in
                    Button {
                        save { try await $0.addToPlaylist(playlist.id, songIds: songs.map(\.id)) }
                    } label: {
                        HStack(spacing: 12) {
                            Artwork(id: playlist.coverArt, size: 120, corner: 5).frame(width: 44, height: 44)
                            Text(playlist.name).foregroundStyle(.primary)
                        }
                    }
                }
            }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .alert("Couldn’t Save to Playlist", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) { Button("OK", role: .cancel) {} } message: { Text(error ?? "") }
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { close() }.disabled(saving) }
            .alert("New Playlist", isPresented: $showNew) {
                TextField("Playlist Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    save { try await $0.createPlaylist(name: name, songIds: songs.map(\.id)) }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save(_ write: @escaping (SubsonicClient) async throws -> Void) {
        guard !saving, let client = model.client else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await write(client)
                await model.refreshPlaylists()
                close()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func close() {
        router.playlistPickerSongs = nil
        dismiss()
    }
}

// MARK: - Favourites

struct LovedView: View {
    @Environment(AppModel.self) private var model
    @State private var starred: Starred?
    @State private var failed = false

    var body: some View {
        ScrollView {
            if failed && starred == nil {
                ContentUnavailableView {
                    Label("Couldn\u{2019}t Load Favourites", systemImage: "exclamationmark.circle")
                } actions: {
                    Button("Retry") { Task { await load() } }
                }
                .padding(.top, 60)
            } else if let starred {
                let songs = starred.song ?? []
                VStack(alignment: .leading, spacing: 26) {
                    if songs.isEmpty && (starred.album ?? []).isEmpty && (starred.artist ?? []).isEmpty {
                        EmptyStateView(title: "No Favourites Yet", systemImage: "star", message: "Tap the star on songs, albums and artists to see them here.")
                            .padding(.top, 60)
                    }
                    ArtistShelf(title: "Artists", artists: starred.artist ?? [])
                    AlbumShelf(title: "Albums", albums: starred.album ?? [])
                    if !songs.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ShelfHeader(title: "Songs")
                            PlayShuffleButtons(play: { model.playFromLibrary(songs) }, shuffle: { model.playFromLibrary(songs, shuffled: true) })
                                .padding(.horizontal).padding(.vertical, 8)
                            ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                                SongRow(song: song) { model.playFromLibrary(songs, startAt: i) }.padding(.horizontal)
                            }
                        }
                    }
                }
                .padding(.vertical)
            } else {
                ProgressView().padding(80).frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Favourites")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        do {
            starred = try await model.client?.starred()
            failed = false
        } catch { if !Task.isCancelled { failed = true } }
    }
}

// MARK: - Downloads

struct DownloadsView: View {
    @Environment(DownloadManager.self) private var downloads
    @State private var category: DownloadCategory = .albums
    @State private var query = ""
    @State private var confirm = false

    var body: some View {
        List {
            Picker("Downloads", selection: $category) {
                ForEach(DownloadCategory.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            if let issue = downloads.downloadIssue {
                Label(issue, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.secondary)
            }

            switch category {
            case .albums:
                let albums = downloads.albums.filter { $0.tracks.contains { $0.matchesDownloadSearch(query) } }
                if albums.isEmpty { emptyState("Albums") }
                ForEach(albums, id: \.id) { album in
                    NavigationLink {
                        OfflineTracksView(title: album.name, tracks: album.tracks, albumID: album.id)
                    } label: {
                        VStack(alignment: .leading) {
                            Label(album.name, systemImage: "square.stack")
                            if let saved = downloads.savedAlbum(album.id) {
                                Text(downloads.status(for: saved.tracks)).font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("\(album.tracks.count) tracks saved").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            case .playlists:
                let playlists = downloads.playlists.filter { playlist in
                    query.isEmpty || playlist.name.localizedStandardContains(query)
                        || playlist.tracks.contains { $0.matchesDownloadSearch(query) }
                }
                if playlists.isEmpty { emptyState("Playlists") }
                ForEach(playlists) { playlist in
                    NavigationLink {
                        OfflineTracksView(title: playlist.name, tracks: playlist.tracks, playlist: playlist)
                    } label: {
                        Label(playlist.name, systemImage: "music.note.list")
                    }
                }
            case .songs:
                let songs = downloads.sortedSongs.filter { $0.matchesDownloadSearch(query) }
                if songs.isEmpty && !downloads.missingStandaloneTracks.contains(where: { $0.matchesDownloadSearch(query) }) { emptyState("Songs") }
                StandaloneDownloadRows(query: query)
                OfflineTrackRows(tracks: songs, allowRemoval: true)
            }

            if !downloads.inProgress.isEmpty {
                Label("Downloading \(downloads.inProgress.count) songs…", systemImage: "arrow.down.circle.dotted")
                    .foregroundStyle(.secondary)
            }
            Text(ByteCountFormatter.string(fromByteCount: downloads.totalBytes, countStyle: .file) + " used")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .listStyle(.plain)
        .navigationTitle("Downloaded")
        .searchable(text: $query, prompt: "Find downloaded music")
        .toolbar {
            if !downloads.songs.isEmpty || !downloads.playlists.isEmpty || !downloads.inProgress.isEmpty || !downloads.albums.isEmpty || !downloads.missingStandaloneTracks.isEmpty {
                Button("Remove All", role: .destructive) { confirm = true }
            }
        }
        .confirmationDialog("Remove all downloaded music from this iPhone?", isPresented: $confirm) {
            Button("Remove All Downloads", role: .destructive) { downloads.removeAll() }
        }
    }

    private func emptyState(_ title: String) -> some View {
        Text(query.isEmpty ? "No Downloaded \(title)" : "No Matching \(title)")
            .foregroundStyle(.secondary)
    }
}

struct OfflineTracksView: View {
    let title: String
    let tracks: [Song]
    var playlist: DownloadedPlaylist? = nil
    var albumID: String? = nil
    @Environment(DownloadManager.self) private var downloads

    var body: some View {
        let album = albumID.flatMap { id in downloads.albums.first { $0.id == id } }
        let available = (albumID == nil ? tracks : album?.tracks ?? []).filter { downloads.isDownloaded($0.id) }
        List {
            if let albumID, let saved = downloads.savedAlbum(albumID) { OfflineAlbumActions(album: saved) }
            if let playlist { OfflinePlaylistActions(playlist: playlist) }
            OfflineTrackRows(tracks: available)
        }
        .navigationTitle(title)
    }
}

private struct OfflineTrackRows: View {
    let tracks: [Song]
    var allowRemoval = false
    @Environment(AppModel.self) private var model
    @Environment(DownloadManager.self) private var downloads

    var body: some View {
        if !tracks.isEmpty {
            PlayShuffleButtons(
                play: { model.playFromLibrary(tracks) },
                shuffle: { model.playFromLibrary(tracks, shuffled: true) }
            )
            ForEach(Array(tracks.enumerated()), id: \.offset) { index, song in
                SongRow(song: song) { model.playFromLibrary(tracks, startAt: index) }
                    .deleteDisabled(!downloads.canRemoveTrack(song.id))
            }
            .onDelete(perform: allowRemoval ? remove : nil)
        }
    }

    private func remove(_ offsets: IndexSet) {
        downloads.removeTracks(offsets.map { tracks[$0].id })
    }
}

struct ListeningHistoryView: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player

    var body: some View {
        List {
            if player.listeningHistory.isEmpty {
                ContentUnavailableView("No Listening History", systemImage: "clock.arrow.circlepath",
                                       description: Text("Tracks you play on this device appear here."))
            }
            ForEach(player.listeningHistory) { entry in
                VStack(alignment: .leading, spacing: 0) {
                    SongRow(song: entry.song) { model.playFromLibrary([entry.song]) }
                    Text(entry.playedAt, format: .dateTime.day().month().hour().minute())
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Listening History")
    }
}
