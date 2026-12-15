import SwiftUI
import WatchKit

@main
struct SoundBaseWatchApp: App {
    @State private var store = WatchStore()
    @State private var session = WatchSession()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(store)
                .environment(store.player)
                .environment(session)
                .tint(session.accent.color)
                .onAppear { session.start(store: store) }
                .onOpenURL { url in
                    if url.scheme == "soundbase-watch" && url.host == "now-playing" {
                        store.path = [.nowPlaying]
                    }
                }
                #if DEBUG
                .task { await WatchScreenshotDirector.run(store: store, session: session) }
                #endif
        }
    }
}

struct WatchRootView: View {
    @Environment(WatchStore.self) private var store
    @Environment(WatchSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $store.path) {
            List {
                NavigationLink(value: WatchRoute.nowPlaying) {
                    Label {
                        VStack(alignment: .leading) {
                            Text("Now Playing").font(.headline)
                            Text(session.currentTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    } icon: { Image(systemName: session.device.icon) }
                }
                if store.client != nil, !store.recents.items.isEmpty {
                    Section("Recently Played") {
                        ForEach(store.recents.items.prefix(4)) { item in
                            NavigationLink { RecentItemView(item: item) } label: {
                                HStack {
                                    WatchArtwork(id: item.coverArt).frame(width: 32, height: 32)
                                    Text(item.name).lineLimit(2)
                                }
                            }
                        }
                    }
                }
                Section("Library") {
                    NavigationLink { DownloadedWatchView() } label: { Label("Downloaded", systemImage: "arrow.down.circle.fill") }
                    if store.client != nil {
                        NavigationLink { SearchWatchView() } label: { Label("Search", systemImage: "magnifyingglass") }
                        NavigationLink { PlaylistsWatchView() } label: { Label("Playlists", systemImage: "music.note.list") }
                        NavigationLink { ArtistsWatchView() } label: { Label("Artists", systemImage: "music.mic") }
                        NavigationLink { AlbumsWatchView() } label: { Label("Albums", systemImage: "square.stack.fill") }
                        NavigationLink {
                            RemoteSongList(title: "Favourites") { client in try await client.starred().song ?? [] }
                        } label: { Label("Favourites", systemImage: "star.fill") }
                        NavigationLink {
                            RemoteSongList(title: "Discovery Mix") { client in try await client.randomSongs(size: 40) }
                        } label: { Label("Discovery Mix", systemImage: "sparkles") }
                    }
                }
                if store.client == nil {
                    Text("Open SoundBase on your iPhone and sign in. The Watch picks up your server automatically.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("SoundBase")
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { store.player.persist() }
            }
            .navigationDestination(for: WatchRoute.self) { route in
                switch route {
                case .nowPlaying: WatchNowPlayingView()
                case .downloaded: DownloadedWatchView()
                case .playlists: PlaylistsWatchView()
                case .albums: AlbumsWatchView()
                case .album(let id, let name):
                    RemoteSongList(title: name, albumID: id) { client in try await client.album(id)?.song ?? [] }
                case .artist(let id, let name): ArtistWatchView(artist: Artist(id: id, name: name))
                case .artistNamed(let name): ArtistLookupView(name: name)
                }
            }
        }
    }
}

enum WatchRoute: Hashable {
    case nowPlaying, downloaded, playlists, albums
    case album(id: String, name: String)
    case artist(id: String, name: String)
    case artistNamed(String)
}

// MARK: - Now Playing

struct WatchNowPlayingView: View {
    @Environment(WatchSession.self) private var session
    @Environment(WatchPlayer.self) private var player
    @Environment(WatchStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var page = Page.playback
    @State private var showingDevices = false

    private enum Page { case playback, queue }

    private var local: Bool { session.device == .watch }
    private var hasTrack: Bool { local ? player.current != nil : session.phoneIsPlayingSomething }
    private var controlsEnabled: Bool { hasTrack && session.availableDevices.contains(session.device) && !session.switching }
    private var upNext: [String] {
        if !local { return session.upNext }
        return player.queue.dropFirst(player.index + 1).prefix(12).map { $0.title }
    }

    var body: some View {
        TabView(selection: $page) {
            GeometryReader { geo in
                VStack(spacing: 4) {
                    WatchDeviceButton(showing: $showingDevices)
                        .buttonStyle(.plain)
                        .font(.caption2)

                    artwork
                        .frame(width: artworkSize(for: geo.size.height), height: artworkSize(for: geo.size.height))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .leading) {
                            if controlsEnabled && session.device != .mac {
                                CrownVolumeControl(
                                    origin: local ? .local : .companion,
                                    focused: page == .playback && scenePhase == .active && !showingDevices
                                )
                                .id(session.device)
                                .frame(width: 44, height: 44)
                                .accessibilityLabel("Volume")
                            }
                        }
                        .overlay(alignment: .trailing) {
                            let loved = local ? session.localLoved : session.loved
                            transport(loved ? "Remove Favourite" : "Add Favourite",
                                      icon: loved ? "star.fill" : "star", command: .love)
                                .frame(width: 44)
                                .foregroundStyle(loved ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                                .disabled(!controlsEnabled || (local && store.client == nil))
                        }
                        .padding(.top, 3)

                    VStack(spacing: 0) {
                        Text(session.currentTitle).font(.headline).lineLimit(1)
                        if let artist = local ? player.current?.artist : session.artist, !artist.isEmpty {
                            Button { openArtist(artist) } label: {
                                Text(artist).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens the artist")
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 5)

                    HStack(spacing: 0) {
                        transport("Previous track", icon: "backward.fill", command: .previous)
                        transport(session.playing ? "Pause" : "Play",
                                  icon: session.playing ? "pause.fill" : "play.fill", command: .togglePlay)
                        transport("Next track", icon: "forward.fill", command: .next)
                    }
                    .disabled(!controlsEnabled)

                    if hasTrack {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let duration = local ? Double(player.current?.duration ?? 0) : session.duration
                            let elapsed = local ? player.elapsed : session.elapsed(at: context.date)
                            if duration > 0 {
                                ScrubBar(elapsed: min(duration, elapsed), duration: duration, enabled: controlsEnabled) { session.control(.seek, position: $0) }
                            }
                        }
                    }
                    if session.switching { ProgressView().controlSize(.mini) }
                    if let error = session.commandError ?? (local ? player.error : nil) {
                        Text(error).font(.caption2).foregroundStyle(.secondary)
                    } else if !local && !session.availableDevices.contains(session.device) {
                        Text("\(session.device.name) unavailable").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 4)
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .containerBackground(session.accent.color.gradient.opacity(0.38), for: .tabView)
            .tag(Page.playback)

            List {
                if hasTrack {
                    let shuffleOn = local ? player.shuffleOn : session.shuffleOn
                    let repeatMode = local ? player.repeatMode.rawValue : session.repeatRaw
                    HStack(spacing: 8) {
                        Button { session.control(.toggleShuffle) } label: {
                            Label("Shuffle", systemImage: "shuffle").labelStyle(.iconOnly).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(shuffleOn ? .accentColor : .gray)
                        .accessibilityLabel("Shuffle")
                        .accessibilityValue(shuffleOn ? "On" : "Off")
                        Button { session.control(.cycleRepeat) } label: {
                            Label("Repeat", systemImage: repeatMode == "one" ? "repeat.1" : "repeat")
                                .labelStyle(.iconOnly).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(repeatMode == "off" ? .gray : .accentColor)
                        .accessibilityLabel("Repeat")
                        .accessibilityValue(repeatMode == "off" ? "Off" : repeatMode == "all" ? "All" : "One")
                    }
                    .disabled(!controlsEnabled)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                Section("Up Next") {
                    if local {
                        let upcoming = player.upcoming
                        if upcoming.isEmpty { Text("Nothing queued").foregroundStyle(.secondary) }
                        ForEach(Array(upcoming.enumerated()), id: \.offset) { index, song in
                            Button { session.control(.jump, index: index) } label: {
                                HStack {
                                    WatchArtwork(id: song.coverArt).frame(width: 30, height: 30)
                                    VStack(alignment: .leading) {
                                        Text(song.title).font(.footnote).lineLimit(1)
                                        Text(song.artist ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                            }
                        }
                    } else {
                        if upNext.isEmpty { Text("Nothing queued").foregroundStyle(.secondary) }
                        ForEach(Array(upNext.enumerated()), id: \.offset) { index, title in
                            Button { session.control(.jump, index: index) } label: {
                                Text(title).font(.footnote).lineLimit(2)
                            }
                            .disabled(!controlsEnabled)
                        }
                    }
                }
            }
            .tag(Page.queue)
        }
        .tabViewStyle(.verticalPage)
        .task(id: player.current?.id) { await session.refreshLocalFavourite() }
    }

    /// Everything on the Playback page must fit without scrolling, otherwise the Digital Crown
    /// scrolls the page instead of changing the volume. Artwork takes whatever height is left.
    private func openArtist(_ name: String) {
        if let id = local ? player.current?.artistId : session.artistID, !id.isEmpty {
            store.path.append(.artist(id: id, name: name))
        } else {
            store.path.append(.artistNamed(name))
        }
    }

    private func artworkSize(for height: CGFloat) -> CGFloat {
        max(44, min(74, height - 168))
    }

    private var artwork: some View {
        Group {
            if let image = local ? player.currentArtwork : session.artwork {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(.white.opacity(0.14)).overlay {
                    Image(systemName: "music.note").font(.title2)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func transport(_ title: String, icon: String, command: WatchCommand) -> some View {
        Button { session.control(command) } label: {
            Image(systemName: icon)
                .font(command == .togglePlay ? .title2 : .body)
                .frame(maxWidth: .infinity, minHeight: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// Progress bar. On the Watch's own playback, tap along it to jump there (a tap, not a drag, so
/// swiping up to Up Next still works from the bottom of the screen).
private struct ScrubBar: View {
    let elapsed: Double
    let duration: Double
    let enabled: Bool
    let onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22))
                Capsule().fill(.tint).frame(width: geo.size.width * (duration > 0 ? min(1, elapsed / duration) : 0))
            }
            .frame(height: 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture().onEnded { value in
                    onSeek(min(max(value.location.x / max(geo.size.width, 1), 0), 1) * duration)
                },
                including: enabled ? .all : .none
            )
        }
        .frame(height: 26)
        .accessibilityElement()
        .accessibilityLabel("Track progress")
        .accessibilityValue("\(Int(elapsed / 60)) minutes \(Int(elapsed) % 60) seconds of \(Int(duration / 60)) minutes \(Int(duration) % 60) seconds")
        .accessibilityAdjustableAction { direction in
            guard enabled else { return }
            switch direction {
            case .increment: onSeek(min(duration, elapsed + 10))
            case .decrement: onSeek(max(0, elapsed - 10))
            @unknown default: break
            }
        }
    }
}

private struct CrownVolumeControl: WKInterfaceObjectRepresentable {
    let origin: WKInterfaceVolumeControl.Origin
    let focused: Bool

    final class Coordinator {
        var focused = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeWKInterfaceObject(context: Context) -> WKInterfaceVolumeControl {
        WKInterfaceVolumeControl(origin: origin)
    }

    func updateWKInterfaceObject(_ control: WKInterfaceVolumeControl, context: Context) {
        guard context.coordinator.focused != focused else { return }
        context.coordinator.focused = focused
        if focused {
            control.focus()
        } else {
            control.resignFocus()
        }
    }

    static func dismantleWKInterfaceObject(_ control: WKInterfaceVolumeControl, coordinator: Coordinator) {
        if coordinator.focused { control.resignFocus() }
    }
}

private struct WatchDeviceButton: View {
    @Environment(WatchSession.self) private var session
    @Environment(WatchPlayer.self) private var player
    @Binding var showing: Bool
    @State private var showingOutput = false

    private var local: Bool { session.device == .watch }
    private var title: String { local ? (player.outputName ?? "Choose Output") : session.device.name }
    private var icon: String { local ? player.outputIcon : session.device.icon }

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 5) {
                Label(title, systemImage: icon).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2)
            }
        }
        .accessibilityLabel(local ? "Playing on Apple Watch through \(player.outputName ?? "no output"). Change device or output"
                                  : "Playing on \(session.device.name). Change device")
        .disabled(session.switching)
        .sheet(isPresented: $showing) {
            NavigationStack {
                List {
                    Section("Play on") {
                        ForEach(session.availableDevices) { device in
                            Button {
                                showing = false
                                Task { await session.select(device) }
                            } label: {
                                Label(device.name, systemImage: device == session.device ? "checkmark" : device.icon)
                            }
                        }
                    }
                    if local {
                        Section("Apple Watch audio") {
                            Button { showingOutput = true } label: {
                                Label(player.outputName ?? "Choose AirPods or speaker", systemImage: player.outputIcon)
                            }
                        }
                    }
                }
                .navigationTitle("Play on")
                .sheet(isPresented: $showingOutput) { NowPlayingView() }
            }
        }
        .onAppear { player.refreshOutput() }
    }
}

// MARK: - Library on the Watch

struct DownloadedWatchView: View {
    @Environment(WatchStore.self) private var store
    @State private var query = ""

    var body: some View {
        let downloads = store.downloads
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let playlists = downloads.playlists.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
        let albums = downloads.albums.filter {
            q.isEmpty || $0.name.localizedCaseInsensitiveContains(q)
                || ($0.tracks.first?.artist ?? "").localizedCaseInsensitiveContains(q)
        }
        List {
            if let issue = downloads.downloadIssue {
                Text(issue).font(.footnote).foregroundStyle(.secondary)
            }
            if !playlists.isEmpty {
                Section("Playlists") {
                    ForEach(playlists) { playlist in
                        NavigationLink(playlist.name) {
                            DownloadedSongsView(title: playlist.name, playlist: playlist)
                        }
                    }
                }
            }
            ForEach(albums) { album in
                NavigationLink {
                    DownloadedSongsView(albumKey: album.id, title: album.name)
                } label: {
                    HStack {
                        if let song = album.tracks.first { DownloadedArtwork(song: song) }
                        VStack(alignment: .leading) {
                            Text(album.name).lineLimit(1)
                            if let saved = downloads.savedAlbum(album.id) {
                                Text(downloads.status(for: saved.tracks)).font(.caption2).foregroundStyle(.secondary)
                            } else if let artist = album.tracks.first?.artist {
                                Text(artist).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
            }
            if !q.isEmpty && playlists.isEmpty && albums.isEmpty {
                Text("No downloads match “\(q)”").font(.footnote).foregroundStyle(.secondary)
            } else if q.isEmpty && (!downloads.songs.isEmpty || !downloads.missingStandaloneTracks.isEmpty) {
                NavigationLink("All Songs") { DownloadedSongsView(title: "All Songs") }
            }
            if !q.isEmpty {
                EmptyView()
            } else if downloads.albums.isEmpty && downloads.playlists.isEmpty && downloads.missingStandaloneTracks.isEmpty {
                Text("Download playlists or albums to listen without your iPhone.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text(ByteCountFormatter.string(fromByteCount: downloads.totalBytes, countStyle: .file) + " used")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .searchable(text: $query, prompt: "Downloads")
        .navigationTitle("Downloaded")
    }
}

private struct DownloadedArtwork: View {
    let song: Song
    @Environment(WatchStore.self) private var store
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Rectangle().fill(.secondary.opacity(0.2)).overlay { Image(systemName: "music.note") } }
        }
        .frame(width: 36, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: song.coverArt) { image = store.savedArtwork(for: song) }
    }
}

private struct DownloadedSongsView: View {
    var albumKey: String?
    let title: String
    var playlist: DownloadedPlaylist? = nil
    @Environment(WatchStore.self) private var store
    @Environment(WatchSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRemove = false
    @State private var showingDevices = false

    var body: some View {
        let downloads = store.downloads
        let album = albumKey.flatMap { id in downloads.albums.first { $0.id == id } }
        let savedAlbum = albumKey.flatMap(downloads.savedAlbum)
        let tracks = playlist?.tracks ?? (albumKey == nil ? downloads.sortedSongs : album?.tracks ?? [])
        let songs = tracks.filter { downloads.isDownloaded($0.id) }
        List {
            if playlist != nil || savedAlbum != nil {
                Text(downloads.status(for: tracks)).foregroundStyle(.secondary)
                let failedCount = Set(tracks.map(\.id)).intersection(downloads.failedDownloads).count
                if failedCount > 0 {
                    Text(failedCount == 1 ? "1 failed track" : "\(failedCount) failed tracks")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if tracks.contains(where: { !downloads.isDownloaded($0.id) }) {
                    Button("Retry Missing") {
                        if let playlist { downloads.downloadPlaylist(playlist) }
                        if let savedAlbum { downloads.downloadAlbum(savedAlbum) }
                    }
                    .disabled(!downloads.canRequestDownloads() || tracks.contains { downloads.inProgress.contains($0.id) })
                }
                Button("Remove Download", role: .destructive) { confirmRemove = true }
            }
            if albumKey == nil && playlist == nil {
                ForEach(downloads.missingStandaloneTracks) { track in
                    VStack(alignment: .leading) {
                        Text(track.title)
                        if let failure = downloads.failure(for: track.id) {
                            Text(failure).font(.caption2).foregroundStyle(.secondary)
                        }
                        Button("Retry") { downloads.download([track]) }
                            .disabled(!downloads.canRequestDownloads() || downloads.inProgress.contains(track.id))
                        Button("Cancel Download", role: .destructive) { downloads.remove(track.id) }
                    }
                }
            }
            if songs.isEmpty { Text("No downloaded songs").foregroundStyle(.secondary) }
            else {
                PlayButtons(songs: songs, alwaysStartSelection: playlist != nil)
                WatchDeviceButton(showing: $showingDevices)
                ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                    WatchSongRow(song: song, menu: false) { Task { await session.play(songs, startAt: index) } }
                        .deleteDisabled(playlist != nil || !downloads.canRemoveTrack(song.id))
                }
                .onDelete { offsets in
                    if playlist == nil { downloads.removeTracks(offsets.map { songs[$0].id }) }
                }
            }
        }
        .navigationTitle(title)
        .confirmationDialog("Remove this download?", isPresented: $confirmRemove) {
            Button("Remove Download", role: .destructive) {
                if let playlist { downloads.removePlaylist(playlist.id) }
                if let savedAlbum { downloads.removeAlbum(savedAlbum.id) }
                dismiss()
            }
        }
        .alert("Playback", isPresented: Binding(
            get: { session.commandError != nil },
            set: { if !$0 { session.dismissError() } }
        )) {
            Button("OK") { session.dismissError() }
        } message: {
            Text(session.commandError ?? "")
        }
    }
}

/// Shown when a server request fails, so an empty screen is never mistaken for an empty library.
private struct LoadFailedRow: View {
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Couldn’t load", systemImage: "wifi.exclamationmark").font(.footnote)
            Text("Check your connection and server.").font(.caption2).foregroundStyle(.secondary)
            Button("Try Again", action: retry)
        }
        .listRowBackground(Color.clear)
    }
}

struct PlaylistsWatchView: View {
    @Environment(WatchStore.self) private var store
    @State private var playlists: [Playlist]?
    @State private var failed = false
    @State private var query = ""

    private var shown: [Playlist] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return (playlists ?? []).filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        List {
            if failed {
                LoadFailedRow { Task { await load() } }
            } else if playlists == nil {
                ProgressView()
            } else if shown.isEmpty {
                Text(query.isEmpty ? "No playlists yet" : "No results").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(shown) { playlist in
                NavigationLink {
                    RemoteSongList(title: playlist.name, playlistID: playlist.id) { client in try await client.playlist(playlist.id)?.entry ?? [] }
                } label: {
                    VStack(alignment: .leading) {
                        Text(playlist.name).lineLimit(2)
                        Text("\(playlist.songCount ?? 0) songs").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Playlists")
        .navigationTitle("Playlists")
        .task { if playlists == nil { await load() } }
    }

    private func load() async {
        guard let client = store.client else { failed = true; return }
        failed = false
        do { playlists = try await client.playlists() } catch { if !Task.isCancelled { failed = true } }
    }
}

/// The whole album library, loaded in pages, sorted by album or artist, with an A–Z jump.
struct AlbumsWatchView: View {
    @Environment(WatchStore.self) private var store
    enum Sort: String { case name = "alphabeticalByName", artist = "alphabeticalByArtist" }
    @State private var sort = Sort.name
    @State private var albums: [Album] = []
    @State private var loading = true
    @State private var failed = false
    @State private var query = ""
    @State private var showingJump = false

    private func letter(for album: Album) -> String {
        let key = (sort == .artist ? album.artist ?? album.name : album.name)
            .trimmingCharacters(in: .whitespaces)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .uppercased()
        guard let first = key.first, first.isLetter else { return "#" }
        return String(first)
    }

    private var sections: [(name: String, albums: [Album])] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = albums.filter {
            q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) || ($0.artist ?? "").localizedCaseInsensitiveContains(q)
        }
        let grouped = Dictionary(grouping: filtered, by: letter(for:))
        return grouped.keys.sorted { $0 == "#" ? true : $1 == "#" ? false : $0 < $1 }.map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        let sections = sections
        ScrollViewReader { proxy in
            List {
                if query.isEmpty {
                    Picker("Sort by", selection: $sort) {
                        Text("Album").tag(Sort.name)
                        Text("Artist").tag(Sort.artist)
                    }
                }
                if failed && albums.isEmpty {
                    LoadFailedRow { Task { await load() } }
                }
                ForEach(sections, id: \.name) { section in
                    Section(section.name) {
                        ForEach(section.albums) { album in
                            NavigationLink {
                                RemoteSongList(title: album.name, albumID: album.id) { client in try await client.album(album.id)?.song ?? [] }
                            } label: { AlbumWatchRow(album: album) }
                        }
                    }
                    .id(section.name)
                }
                if loading && !failed { ProgressView() }
                else if albums.isEmpty && !failed { Text("No albums").font(.footnote).foregroundStyle(.secondary) }
                else if !query.isEmpty && sections.isEmpty { Text("No results").font(.footnote).foregroundStyle(.secondary) }
            }
            .toolbar {
                if query.isEmpty && sections.count > 1 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showingJump = true } label: { Text("A–Z").font(.caption2.bold()).foregroundStyle(.white) }
                            .accessibilityLabel("Jump to letter")
                    }
                }
            }
            .sheet(isPresented: $showingJump) {
                LetterJumpView(letters: sections.map(\.name)) { letter in
                    showingJump = false
                    withAnimation { proxy.scrollTo(letter, anchor: .top) }
                }
            }
        }
        .searchable(text: $query, prompt: "Albums")
        .navigationTitle("Albums")
        .task(id: sort) { await load() }
    }

    /// Pages of 500 (the server maximum) appear as they arrive, so big libraries start showing at once.
    private func load() async {
        guard let client = store.client else { failed = true; loading = false; return }
        failed = false
        loading = true
        albums = []
        var offset = 0
        do {
            while true {
                let page = try await client.albumList(sort.rawValue, size: 500, offset: offset)
                albums += page
                if page.count < 500 { break }
                offset += 500
            }
        } catch { if !Task.isCancelled { failed = true } }
        loading = false
    }
}

// MARK: - Artists and search

/// All artists from the server, grouped by initial, with an on-watch filter.
struct ArtistsWatchView: View {
    @Environment(WatchStore.self) private var store
    @State private var index: [ArtistIndexEntry]?
    @State private var failed = false
    @State private var query = ""
    @State private var showingJump = false

    private var sections: [(name: String, artists: [Artist])] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return (index ?? []).compactMap { entry in
            let artists = (entry.artist ?? []).filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
            return artists.isEmpty ? nil : (entry.name, artists)
        }
    }

    private var canJump: Bool { query.isEmpty && sections.count > 1 }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if failed { LoadFailedRow { Task { await load() } } }
                ForEach(sections, id: \.name) { section in
                    Section(section.name) {
                        ForEach(section.artists) { artist in
                            NavigationLink { ArtistWatchView(artist: artist) } label: { ArtistWatchRow(artist: artist) }
                        }
                    }
                    .id(section.name)
                }
            }
            .overlay {
                if index == nil && !failed { ProgressView() }
                else if sections.isEmpty && !failed {
                    Text(query.isEmpty ? "No artists" : "No results").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .toolbar {
                if canJump {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showingJump = true } label: { Text("A–Z").font(.caption2.bold()).foregroundStyle(.white) }
                            .accessibilityLabel("Jump to letter")
                    }
                }
            }
            .sheet(isPresented: $showingJump) {
                LetterJumpView(letters: sections.map(\.name)) { letter in
                    showingJump = false
                    withAnimation { proxy.scrollTo(letter, anchor: .top) }
                }
            }
        }
        .searchable(text: $query, prompt: "Artists")
        .navigationTitle("Artists")
        .task { if index == nil { await load() } }
    }

    private func load() async {
        guard let client = store.client else { failed = true; return }
        failed = false
        do { index = try await client.artists() } catch { if !Task.isCancelled { failed = true } }
    }
}

/// Step through letters with the Digital Crown (one letter per click) or a vertical swipe,
/// then tap the big letter to jump the list there. Deliberately not scrollable, so the crown
/// belongs to this view alone.
private struct LetterJumpView: View {
    let letters: [String]
    let onPick: (String) -> Void
    @State private var position = 0.0
    @State private var dragStart: Double?

    private var selected: Int { min(max(Int(position.rounded()), 0), letters.count - 1) }
    private var maxPosition: Double { Double(max(letters.count - 1, 0)) }

    var body: some View {
        VStack(spacing: 6) {
            Text(letters[selected])
                .font(.system(size: 72, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.tint, in: RoundedRectangle(cornerRadius: 24))
                .contentShape(RoundedRectangle(cornerRadius: 24))
                .onTapGesture { onPick(letters[selected]) }
                .accessibilityElement()
                .accessibilityLabel("Jump to \(letters[selected])")
                .accessibilityValue("\(selected + 1) of \(letters.count)")
                .accessibilityAddTraits(.isButton)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: position = min(position.rounded() + 1, maxPosition)
                    case .decrement: position = max(position.rounded() - 1, 0)
                    @unknown default: break
                    }
                }
            Text("Turn the Digital Crown or swipe, then tap")
                .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    let start = dragStart ?? position
                    dragStart = start
                    position = min(max(start - value.translation.height / 24, 0), maxPosition)
                }
                .onEnded { _ in dragStart = nil }
        )
        .focusable()
        .digitalCrownRotation($position, from: 0, through: maxPosition, by: 1,
                              sensitivity: .high, isContinuous: false, isHapticFeedbackEnabled: true)
    }
}

private struct ArtistWatchRow: View {
    let artist: Artist

    var body: some View {
        HStack {
            WatchArtwork(id: artist.artworkID).frame(width: 36, height: 36).clipShape(Circle())
            VStack(alignment: .leading) {
                Text(artist.name).lineLimit(1)
                if let count = artist.albumCount {
                    Text(count == 1 ? "1 album" : "\(count) albums").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// One artist: top songs plus their albums.
struct ArtistWatchView: View {
    let artist: Artist
    @Environment(WatchStore.self) private var store
    @State private var albums: [Album]?
    @State private var failed = false

    var body: some View {
        List {
            NavigationLink {
                RemoteSongList(title: artist.name) { client in try await client.topSongs(artist: artist.name, count: 30) }
            } label: { Label("Top Songs", systemImage: "star.fill") }
            if failed {
                LoadFailedRow { Task { await load() } }
            } else if let albums {
                if albums.isEmpty { Text("No albums").foregroundStyle(.secondary) }
                ForEach(albums) { album in
                    NavigationLink { AlbumSongsWatchView(album: album) } label: { AlbumWatchRow(album: album, showArtist: false) }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(artist.name)
        .task { if albums == nil { await load() } }
    }

    private func load() async {
        guard let client = store.client else { failed = true; return }
        failed = false
        do {
            albums = (try await client.artist(artist.id)?.album ?? []).sorted { ($0.year ?? 0) > ($1.year ?? 0) }
        } catch { if !Task.isCancelled { failed = true } }
    }
}

private struct AlbumSongsWatchView: View {
    let album: Album
    var body: some View {
        RemoteSongList(title: album.name, albumID: album.id) { client in try await client.album(album.id)?.song ?? [] }
    }
}

private struct AlbumWatchRow: View {
    let album: Album
    var showArtist = true

    var body: some View {
        HStack {
            WatchArtwork(id: album.coverArt).frame(width: 36, height: 36)
            VStack(alignment: .leading) {
                Text(album.name).lineLimit(1)
                let detail = showArtist ? album.artist : album.year.map(String.init)
                if let detail, !detail.isEmpty {
                    Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}

/// Server-side search across artists, albums and songs.
struct SearchWatchView: View {
    @Environment(WatchStore.self) private var store
    @Environment(WatchSession.self) private var session
    @State private var query = ""
    @State private var results: SearchResult?
    @State private var failed = false

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        List {
            if let results {
                let artists = results.artist ?? [], albums = results.album ?? [], songs = results.song ?? []
                if artists.isEmpty && albums.isEmpty && songs.isEmpty {
                    Text("No results for “\(trimmed)”").font(.footnote).foregroundStyle(.secondary)
                }
                if !artists.isEmpty {
                    Section("Artists") {
                        ForEach(artists) { artist in
                            NavigationLink { ArtistWatchView(artist: artist) } label: { ArtistWatchRow(artist: artist) }
                        }
                        if artists.count >= 6 {
                            NavigationLink("See All Artists") { SearchAllView(query: trimmed, category: .artists) }
                        }
                    }
                }
                if !albums.isEmpty {
                    Section("Albums") {
                        ForEach(albums) { album in
                            NavigationLink { AlbumSongsWatchView(album: album) } label: { AlbumWatchRow(album: album) }
                        }
                        if albums.count >= 8 {
                            NavigationLink("See All Albums") { SearchAllView(query: trimmed, category: .albums) }
                        }
                    }
                }
                if !songs.isEmpty {
                    Section("Songs") {
                        ForEach(Array(songs.enumerated()), id: \.offset) { i, song in
                            WatchSongRow(song: song) { Task { await session.play(songs, startAt: i) } }
                        }
                        if songs.count >= 15 {
                            NavigationLink("See All Songs") { SearchAllView(query: trimmed, category: .songs) }
                        }
                    }
                }
            } else if failed {
                Text("Couldn’t search. Check your connection.").font(.footnote).foregroundStyle(.secondary)
            } else if trimmed.isEmpty {
                Label("Search artists, albums and songs", systemImage: "magnifyingglass")
                    .font(.footnote).foregroundStyle(.secondary)
                if !store.recents.searches.isEmpty {
                    Section("Recent") {
                        ForEach(store.recents.searches, id: \.self) { recent in
                            Button { query = recent } label: { Label(recent, systemImage: "clock") }
                        }
                        Button("Clear Recents", role: .destructive) { store.recents.clearSearches() }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .searchable(text: $query, prompt: "Search")
        .onSubmit(of: .search) { store.recents.recordSearch(trimmed) }
        .navigationTitle("Search")
        .task(id: trimmed) {
            results = nil
            failed = false
            guard !trimmed.isEmpty, let client = store.client else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            do { results = try await client.search(trimmed, artists: 6, albums: 8, songs: 15) }
            catch is CancellationError {}
            catch { if !Task.isCancelled { failed = true } }
        }
        .alert("Playback", isPresented: Binding(
            get: { session.commandError != nil },
            set: { if !$0 { session.dismissError() } }
        )) {
            Button("OK") { session.dismissError() }
        } message: {
            Text(session.commandError ?? "")
        }
    }
}

/// Opens an artist when only the name is known (Now Playing from an iPhone, songs without an artist id).
struct ArtistLookupView: View {
    let name: String
    @Environment(WatchStore.self) private var store
    @State private var artist: Artist?
    @State private var failed = false
    @State private var notFound = false

    var body: some View {
        Group {
            if let artist { ArtistWatchView(artist: artist) }
            else {
                List {
                    if failed { LoadFailedRow { Task { await find() } } }
                    else if notFound { Text("Couldn’t find “\(name)”").font(.footnote).foregroundStyle(.secondary) }
                    else { ProgressView() }
                }
                .navigationTitle(name)
            }
        }
        .task { if artist == nil { await find() } }
    }

    private func find() async {
        guard let client = store.client else { failed = true; return }
        failed = false
        notFound = false
        do {
            let found = try await client.search(name, artists: 5, albums: 0, songs: 0).artist ?? []
            artist = found.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } ?? found.first
            notFound = artist == nil
        } catch { if !Task.isCancelled { failed = true } }
    }
}

/// A recently played album or playlist, opened from Home.
private struct RecentItemView: View {
    let item: WatchRecents.Item

    var body: some View {
        switch item.kind {
        case .album:
            RemoteSongList(title: item.name, albumID: item.id) { client in try await client.album(item.id)?.song ?? [] }
        case .playlist:
            RemoteSongList(title: item.name, playlistID: item.id) { client in try await client.playlist(item.id)?.entry ?? [] }
        }
    }
}

/// The full result list for one Search category.
private struct SearchAllView: View {
    enum Category { case artists, albums, songs }
    let query: String
    let category: Category
    @Environment(WatchStore.self) private var store
    @Environment(WatchSession.self) private var session
    @State private var results: SearchResult?
    @State private var failed = false

    var body: some View {
        List {
            if failed { LoadFailedRow { Task { await load() } } }
            else if let results {
                switch category {
                case .artists:
                    ForEach(results.artist ?? []) { artist in
                        NavigationLink { ArtistWatchView(artist: artist) } label: { ArtistWatchRow(artist: artist) }
                    }
                case .albums:
                    ForEach(results.album ?? []) { album in
                        NavigationLink { AlbumSongsWatchView(album: album) } label: { AlbumWatchRow(album: album) }
                    }
                case .songs:
                    let songs = results.song ?? []
                    ForEach(Array(songs.enumerated()), id: \.offset) { i, song in
                        WatchSongRow(song: song) { Task { await session.play(songs, startAt: i) } }
                    }
                }
            } else { ProgressView() }
        }
        .navigationTitle(query)
        .task { if results == nil { await load() } }
    }

    private func load() async {
        guard let client = store.client else { failed = true; return }
        failed = false
        do {
            switch category {
            case .artists: results = try await client.search(query, artists: 100, albums: 0, songs: 0)
            case .albums: results = try await client.search(query, artists: 0, albums: 100, songs: 0)
            case .songs: results = try await client.search(query, artists: 0, albums: 0, songs: 100)
            }
        } catch { if !Task.isCancelled { failed = true } }
    }
}

/// Songs loaded from the server, with Play, Shuffle and Download for offline use.
struct RemoteSongList: View {
    let title: String
    var playlistID: String? = nil
    var albumID: String? = nil
    let load: (SubsonicClient) async throws -> [Song]
    @Environment(WatchStore.self) private var store
    @Environment(WatchSession.self) private var session
    @State private var songs: [Song]?
    @State private var failed = false
    @State private var showingDevices = false

    private func recordRecent(_ songs: [Song]) {
        if let albumID {
            store.recents.record(.init(kind: .album, id: albumID, name: title, coverArt: songs.first?.coverArt))
        } else if let playlistID {
            store.recents.record(.init(kind: .playlist, id: playlistID, name: title, coverArt: songs.first?.coverArt))
        }
    }

    var body: some View {
        List {
            if failed {
                LoadFailedRow { Task { await reload() } }
            } else if let songs {
                if songs.isEmpty { Text("No songs").foregroundStyle(.secondary) }
                else {
                    PlayButtons(songs: songs, onStart: { recordRecent(songs) })
                    WatchDeviceButton(showing: $showingDevices)
                    downloadButton(songs)
                    ForEach(Array(songs.enumerated()), id: \.offset) { i, song in
                        WatchSongRow(song: song) {
                            recordRecent(songs)
                            Task { await session.play(songs, startAt: i) }
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(title)
        .alert("Playback", isPresented: Binding(
            get: { session.commandError != nil },
            set: { if !$0 { session.dismissError() } }
        )) {
            Button("OK") { session.dismissError() }
        } message: {
            Text(session.commandError ?? "")
        }
        .task { if songs == nil { await reload() } }
    }

    private func reload() async {
        guard let client = store.client else { failed = true; return }
        failed = false
        do { songs = try await load(client) } catch { if !Task.isCancelled { failed = true } }
    }

    @ViewBuilder
    private func downloadButton(_ songs: [Song]) -> some View {
        let downloads = store.downloads
        let done = songs.filter { downloads.isDownloaded($0.id) }.count
        let busy = songs.contains { downloads.inProgress.contains($0.id) }
        let hasSnapshot = playlistID.map { downloads.playlistIndex.playlists[$0] != nil }
            ?? albumID.map { downloads.savedAlbum("id:\($0)") != nil } ?? true
        Button {
            if let playlistID {
                downloads.downloadPlaylist(DownloadedPlaylist(id: playlistID, name: title, tracks: songs))
            } else if let albumID {
                downloads.downloadAlbum(id: albumID, name: title, tracks: songs)
            } else {
                downloads.download(songs)
            }
        } label: {
            if done == songs.count && hasSnapshot {
                Label("Downloaded", systemImage: "checkmark.circle.fill")
            } else if busy {
                Label("Downloading \(done)/\(songs.count)", systemImage: "arrow.down.circle.dotted")
            } else if songs.contains(where: { downloads.failedDownloads.contains($0.id) }) {
                Label("Retry Download", systemImage: "arrow.clockwise")
            } else {
                Label("Download", systemImage: "arrow.down.circle")
            }
        }
        .disabled(!downloads.canRequestDownloads() || busy || (done == songs.count && hasSnapshot))
    }
}

struct PlayButtons: View {
    let songs: [Song]
    var alwaysStartSelection = false
    var onStart: (() -> Void)? = nil
    @Environment(WatchSession.self) private var session

    var body: some View {
        let active = !alwaysStartSelection && songs.contains { $0.id == session.currentSongID }
        let pause = active && session.playing
        HStack(spacing: 8) {
            Button {
                if active { session.control(.togglePlay) }
                else { onStart?(); Task { await session.play(songs) } }
            } label: {
                Label(pause ? "Pause" : "Play", systemImage: pause ? "pause.fill" : "play.fill")
                    .labelStyle(.iconOnly).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel(pause ? "Pause" : "Play")
            Button { onStart?(); Task { await session.play(songs, shuffled: true) } } label: {
                Label("Shuffle", systemImage: "shuffle").labelStyle(.iconOnly).frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Shuffle")
        }
        .disabled(session.switching)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }
}

struct WatchSongRow: View {
    let song: Song
    /// Songs in Downloaded keep swipe-to-delete, so they opt out of the More menu.
    var menu = true
    let action: () -> Void
    @Environment(WatchStore.self) private var store
    @Environment(WatchSession.self) private var session
    @Environment(WatchPlayer.self) private var player
    @State private var starred: Bool?
    @State private var showingMenu = false

    private var isStarred: Bool { starred ?? (song.starred != nil) }
    private var canQueue: Bool { session.device == .watch && player.current != nil }

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading) {
                    Text(song.title).lineLimit(1)
                        .foregroundStyle(session.currentSongID == song.id ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    Text(song.artist ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if store.downloads.isDownloaded(song.id) {
                    Image(systemName: "arrow.down.circle.fill").font(.caption2).foregroundStyle(.secondary)
                } else if store.downloads.inProgress.contains(song.id) {
                    ProgressView().frame(width: 14, height: 14)
                }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if menu {
                Button { showingMenu = true } label: { Label("More", systemImage: "ellipsis") }
                    .tint(.gray)
            }
        }
        .confirmationDialog(song.title, isPresented: $showingMenu, titleVisibility: .visible) {
            if canQueue {
                Button { player.playNext(song) } label: { Label("Play Next", systemImage: "text.insert") }
                Button { player.enqueue(song) } label: { Label("Add to Queue", systemImage: "text.append") }
            }
            if store.client != nil {
                Button { toggleStar() } label: {
                    Label(isStarred ? "Remove Favourite" : "Favourite", systemImage: isStarred ? "star.slash" : "star")
                }
            }
            if !store.downloads.isDownloaded(song.id), !store.downloads.inProgress.contains(song.id),
               store.downloads.canRequestDownloads() {
                Button { store.downloads.download([song]) } label: { Label("Download", systemImage: "arrow.down.circle") }
            }
            if let artist = song.artist, !artist.isEmpty {
                Button {
                    if let id = song.artistId, !id.isEmpty { store.path.append(.artist(id: id, name: artist)) }
                    else { store.path.append(.artistNamed(artist)) }
                } label: { Label("Go to Artist", systemImage: "music.mic") }
            }
            if let albumID = song.albumId, !albumID.isEmpty {
                Button { store.path.append(.album(id: albumID, name: song.album ?? "Album")) } label: {
                    Label("Go to Album", systemImage: "square.stack")
                }
            }
        }
    }

    private func toggleStar() {
        guard let client = store.client else { return }
        let target = !isStarred
        starred = target
        Task {
            do { try await client.setStar(song.id, kind: .song, on: target) }
            catch { starred = !target }
        }
    }
}

struct WatchArtwork: View {
    let id: String?
    @Environment(WatchStore.self) private var store

    var body: some View {
        AsyncImage(url: id.flatMap { store.client?.coverURL($0, size: 100) }) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Color.gray.opacity(0.3)
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}
