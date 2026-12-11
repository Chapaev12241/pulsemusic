import SwiftUI

// Every home shortcut points to an existing playlist or artist. Ranking uses
// actual listening history and likes; empty libraries never receive fake mixes.
struct PulseHomeArtist: Identifiable {
    let id: String
    let name: String
    let tracks: [PulseTrack]
}
struct PulseHomeShortcut: Identifiable {
    enum Destination { case playlist(PulsePlaylistItem), artist(PulseHomeArtist) }
    let id: String
    let title: String
    let destination: Destination
}
struct PulseHomeLibrary {
    let recent: [PulseTrack]
    let playlists: [PulsePlaylistItem]
    let artists: [PulseHomeArtist]
    let quick: [PulseHomeShortcut]
    let musicQuick: [PulseHomeShortcut]
    let moods: [PulseMusicCollection]

    static func make(tracks: [PulseTrack], playlists: [PulsePlaylist], liked: [String], history: [PulseHistory], likedCover: String?) -> Self {
        let recent = PulseLibrary.ordered(history.map(\.id), in: tracks)
        let favourites = PulseLibrary.ordered(liked, in: tracks)
        var rank: [String: Int] = [:]
        for (index, track) in recent.enumerated() { rank[track.id] = index }
        let personal = playlists.enumerated().compactMap { index, playlist -> (Int, Int, PulsePlaylistItem)? in
            let songs = PulseLibrary.ordered(playlist.tracks, in: tracks)
            guard !songs.isEmpty else { return nil }
            let item = PulsePlaylistItem(id: playlist.id, name: playlist.name, symbol: "music.note.list", tracks: songs, cover: playlist.cover)
            return (songs.compactMap { rank[$0.id] }.min() ?? Int.max, index, item)
        }.sorted { a, b in a.0 == b.0 ? a.1 < b.1 : a.0 < b.0 }.map { $0.2 }
        let grouped = Dictionary(grouping: tracks, by: { PulseSearch.key(PulseArtistCatalog.primary($0.artist)) }).filter { !$0.key.isEmpty }
        var orderedKeys: [String] = [], seen = Set<String>()
        for track in recent + favourites {
            let key = PulseSearch.key(PulseArtistCatalog.primary(track.artist))
            if !key.isEmpty && seen.insert(key).inserted { orderedKeys.append(key) }
        }
        let remaining = grouped.keys.filter { !seen.contains($0) }.sorted { a, b in
            let ac = grouped[a]?.count ?? 0, bc = grouped[b]?.count ?? 0
            return ac == bc ? a < b : ac > bc
        }
        orderedKeys += remaining
        let artists = orderedKeys.compactMap { key -> PulseHomeArtist? in
            guard let songs = grouped[key], let first = songs.first else { return nil }
            return PulseHomeArtist(id: key, name: PulseArtistCatalog.primary(first.artist), tracks: songs)
        }
        var shortcuts: [PulseHomeShortcut] = []
        if !favourites.isEmpty {
            let item = PulsePlaylistItem(id: "liked", name: "Понравилось", symbol: "heart.fill", tracks: favourites, cover: likedCover)
            shortcuts.append(PulseHomeShortcut(id: "playlist-liked", title: item.name, destination: .playlist(item)))
        }
        shortcuts += personal.prefix(3).map { PulseHomeShortcut(id: "playlist-" + $0.id, title: $0.name, destination: .playlist($0)) }
        let artistShortcuts = artists.map { PulseHomeShortcut(id: "artist-" + $0.id, title: $0.name, destination: .artist($0)) }
        shortcuts += artistShortcuts.prefix(max(0, 8 - shortcuts.count))
        for playlist in personal.dropFirst(3) where shortcuts.count < 8 {
            shortcuts.append(PulseHomeShortcut(id: "playlist-" + playlist.id, title: playlist.name, destination: .playlist(playlist)))
        }
        return Self(recent: recent, playlists: personal, artists: artists, quick: Array(shortcuts.prefix(8)), musicQuick: Array(artistShortcuts.prefix(8)),
                    moods: PulseMusicCollection.make(tracks).filter { $0.id.hasPrefix("mood-") })
    }
}

struct PulseHomeQuickTile: View {
    let shortcut: PulseHomeShortcut
    let open: () -> Void
    @ScaledMetric(relativeTo: .body) private var artworkSize: CGFloat = 58
    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                artwork
                Text(shortcut.title).font(PulseTheme.body(13, weight: .bold)).foregroundStyle(.white)
                    .lineLimit(2).minimumScaleFactor(0.9).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 8)
            }.frame(maxWidth: .infinity, minHeight: artworkSize, alignment: .leading)
                .background(Color(pulseHex: "#272727"), in: RoundedRectangle(cornerRadius: 5))
                .contentShape(RoundedRectangle(cornerRadius: 5))
        }.buttonStyle(PulseTactileButton()).accessibilityLabel("Открыть: \(shortcut.title)")
    }
    @ViewBuilder private var artwork: some View {
        switch shortcut.destination {
        case .playlist(let item):
            PulsePlaylistCover(cover: item.cover, size: artworkSize, symbol: item.symbol, fallback: item.tracks.first)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        case .artist(let artist):
            PulseArtistPortrait(artist: artist.name, tracks: artist.tracks, size: artworkSize - 6)
                .frame(width: artworkSize, height: artworkSize)
        }
    }
}

struct PulseHomeTrackCard: View {
    let track: PulseTrack
    let play: () -> Void
    var body: some View {
        Button(action: play) {
            VStack(alignment: .leading, spacing: 9) {
                PulseArtworkView(track: track, size: 152, radius: 5)
                Text(track.title).font(PulseTheme.body(15, weight: .bold)).foregroundStyle(.white).lineLimit(2)
                Text(track.artist).font(PulseTheme.body(13)).foregroundStyle(PulseTheme.muted).lineLimit(1)
            }.frame(width: 152, alignment: .topLeading).contentShape(Rectangle())
        }.buttonStyle(PulseTactileButton()).accessibilityLabel("Включить \(track.title), \(track.artist)")
    }
}

struct PulseHomeArtistMixCard: View {
    let artist: PulseHomeArtist
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 9) {
                ZStack(alignment: .bottomLeading) {
                    PulseArtworkView(track: artist.tracks.first, size: 152, radius: 5)
                    Text(artist.name).font(PulseTheme.body(13, weight: .bold)).foregroundStyle(.black).lineLimit(1)
                        .padding(.horizontal, 8).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading)
                        .background(PulseTheme.accent)
                }.frame(width: 152, height: 152).clipShape(RoundedRectangle(cornerRadius: 5))
                Text(artist.name).font(PulseTheme.body(15, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                Text("Треки исполнителя").font(PulseTheme.body(13)).foregroundStyle(PulseTheme.muted)
            }.frame(width: 152, alignment: .topLeading).contentShape(Rectangle())
        }.buttonStyle(PulseTactileButton()).accessibilityLabel("Открыть исполнителя \(artist.name)")
    }
}

struct PulseHomeCollectionCard: View {
    let collection: PulseMusicCollection
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 9) {
                PulseArtworkView(track: collection.tracks.first, size: 152, radius: 5)
                Text(collection.name).font(PulseTheme.body(15, weight: .bold)).foregroundStyle(.white).lineLimit(2)
                Text(collection.caption).font(PulseTheme.body(13)).foregroundStyle(PulseTheme.muted).lineLimit(1)
            }.frame(width: 152, alignment: .topLeading).contentShape(Rectangle())
        }.buttonStyle(PulseTactileButton()).accessibilityLabel("Открыть подборку \(collection.name)")
    }
}

struct PulseHomePlaylistPage: View {
    @ObservedObject var store: PulseStore
    let item: PulsePlaylistItem
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Text("Плейлист").font(PulseTheme.body(13)).foregroundStyle(PulseTheme.muted)
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 40, height: 40) }.buttonStyle(PulseTactileButton()).accessibilityLabel("Закрыть плейлист")
                }
                PulsePlaylistCover(cover: item.cover, size: 208, symbol: item.symbol, fallback: item.tracks.first).frame(maxWidth: .infinity)
                Text(item.name).font(PulseTheme.display(34))
                Text(PulseLibrary.trackCount(item.tracks.count)).font(PulseTheme.body(13)).foregroundStyle(PulseTheme.muted)
                HStack(spacing: 18) {
                    Button { if let first = item.tracks.first { store.play(first, within: item.tracks) } } label: { Label("Слушать", systemImage: "play.fill") }.buttonStyle(PulsePrimaryButton()).disabled(item.tracks.isEmpty)
                    PulsePlaylistDownloadButton(tracks: item.tracks, downloads: store.downloads)
                }
                LazyVStack(spacing: 0) {
                    ForEach(Array(item.tracks.enumerated()), id: \.element.id) { index, track in
                        PulseTrackRow(track: track, index: index + 1) { store.play(track, within: item.tracks) }
                    }
                }
            }.padding(24)
        }.background(Color(pulseHex: "#111111")).preferredColorScheme(.dark)
        #if os(macOS)
        .frame(width: 640, height: 740)
        #endif
    }
}
