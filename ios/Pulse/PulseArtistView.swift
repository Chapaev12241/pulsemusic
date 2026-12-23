import SwiftUI
import ImageIO

// Artist identities use the same normalization in search, player links and pages.
enum PulseArtistCatalog {
    private static let feature = #"(?i)(?:^|\s|[\[(])(?:featuring|feat\.?|ft\.?|при уч(?:астии|\.)|совместно с)\s+"#
    private static let separator = try! NSRegularExpression(pattern: feature + #"|[;,]|\s+(?:&|[xх]|/|×)\s+"#)
    static func credits(_ artist: String, title: String = "") -> [String] {
        var raw = artist
        if let match = title.range(of: feature, options: .regularExpression) {
            raw += "," + title[match.upperBound...].prefix { $0 != ")" && $0 != "]" }
        }
        let split = separator.stringByReplacingMatches(in: raw, range: NSRange(raw.startIndex..., in: raw), withTemplate: ",")
        var seen = Set<String>()
        return split.split(separator: ",").compactMap {
            var name = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.hasSuffix(")") && !name.contains("(") || name.hasSuffix("]") && !name.contains("[") { name.removeLast() }
            let key = PulseSearch.key(name)
            return !key.isEmpty && seen.insert(key).inserted ? name : nil
        }
    }
    static func members(_ track: PulseTrack) -> [String] { credits(track.artist, title: track.title) }
    static func primary(_ name: String) -> String { credits(name).first ?? name }
    static func display(_ key: String, from track: PulseTrack) -> String {
        members(track).first { PulseSearch.key($0) == key } ?? key
    }
    // Index the same track under every credit without duplicating the audio or its ID.
    static func groups(_ tracks: [PulseTrack]) -> [String:[PulseTrack]] {
        var result: [String:[PulseTrack]] = [:]
        for track in tracks {
            for name in members(track) { result[PulseSearch.key(name), default: []].append(track) }
        }
        return result
    }
    static func names(_ groups: [String:[PulseTrack]]) -> [String] {
        groups.compactMap { key, songs in songs.first.map { display(key, from: $0) } }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    static func names(in tracks: [PulseTrack]) -> [String] { names(groups(tracks)) }
    static func tracks(for artist: String, in tracks: [PulseTrack]) -> [PulseTrack] {
        let key = PulseSearch.key(primary(artist))
        return tracks.filter { members($0).contains { PulseSearch.key($0) == key } }
    }
}

struct PulseArtistSelection: Identifiable {
    let name: String
    var id: String { PulseSearch.key(name) }
}

struct PulseArtistPortrait: View {
    let artist: String
    let tracks: [PulseTrack]
    var size: CGFloat = 148
    var circular = true
    @State private var portrait: CGImage?
    private var artworkTracks: [PulseTrack] {
        var seen = Set<String>()
        return Array(tracks.filter { seen.insert($0.artwork ?? $0.id).inserted }.prefix(4))
    }
    var body: some View {
        ZStack {
            Circle().fill(PulseTheme.raised)
            if let portrait {
                Image(decorative: portrait, scale: 1).resizable().scaledToFill()
            } else if artworkTracks.count > 1 {
                let gap: CGFloat = 2
                let tile = (size - gap) / 2
                VStack(spacing: gap) {
                    HStack(spacing: gap) { artwork(at: 0, size: tile); artwork(at: 1, size: tile) }
                    HStack(spacing: gap) { artwork(at: 2, size: tile); artwork(at: 3, size: tile) }
                }
            } else if let track = artworkTracks.first {
                PulseArtworkView(track: track, size: size, radius: 0)
            } else {
                Image(systemName: "music.mic").font(.system(size: size * 0.3, weight: .light)).foregroundStyle(PulseTheme.muted)
            }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: circular ? size / 2 : 0))
        .overlay(RoundedRectangle(cornerRadius: circular ? size / 2 : 0).strokeBorder(PulseTheme.line))
        .task(id: PulseSearch.key(artist)) {
            portrait = nil
            // Empty title requests artist artwork through the existing cache and lookup endpoint.
            let lookup = PulseTrack(id: "artist-" + PulseSearch.key(artist), title: "", artist: artist, album: nil, genres: nil, artwork: nil, audio: "")
            let photo = await PulseArtistPhotoCache.shared.image(artist)
            var image = photo
            if image == nil { image = await PulseArtworkCache.shared.image(for: lookup) }
            if !Task.isCancelled { portrait = image }
        }
        .accessibilityLabel(portrait == nil ? "Обложки релизов \(artist)" : "Изображение исполнителя \(artist)")
    }
    private func artwork(at index: Int, size: CGFloat) -> some View {
        PulseArtworkView(track: artworkTracks[index % artworkTracks.count], size: size, radius: 0)
    }
}

struct PulseArtistCard: View {
    @ObservedObject var store: PulseStore
    let artist: String
    var size: CGFloat = 148
    var onOpen: (() -> Void)? = nil
    var indexedTracks: [PulseTrack]? = nil
    @State private var showing = false
    @State private var hovered = false
    @Environment(\.pulseReducedMotion) private var reducedMotion
    private var tracks: [PulseTrack] { indexedTracks ?? PulseArtistCatalog.tracks(for: artist, in: store.tracks) }
    var body: some View {
        Button {
            onOpen?()
            showing = true
        } label: {
            VStack(spacing: 14) {
                PulseArtistPortrait(artist: artist, tracks: tracks, size: max(72, size - 20))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(PulseTheme.text)
                            .frame(width: 32, height: 32).background(PulseTheme.raised, in: Circle())
                            .opacity(hovered ? 1 : 0).accessibilityHidden(true)
                    }
                VStack(spacing: 6) {
                    Text(artist).font(PulseTheme.body(15, weight: .semibold)).foregroundStyle(PulseTheme.text).lineLimit(2).multilineTextAlignment(.center)
                    Text(PulseLibrary.trackCount(tracks.count)).font(PulseTheme.body(12)).foregroundStyle(PulseTheme.muted)
                }.frame(height: 57, alignment: .top)
            }.frame(width: max(72, size - 20)).padding(10)
                .background(hovered ? PulseTheme.panel : .clear, in: RoundedRectangle(cornerRadius: 24))
        }
        .buttonStyle(PulseTactileButton()).onHover { hovered = $0 }
        .animation(reducedMotion ? nil : .easeOut(duration: 0.18), value: hovered)
        .accessibilityLabel("Исполнитель \(artist), \(PulseLibrary.trackCount(tracks.count))")
        .pulsePage(isPresented: $showing) {
            PulseArtistPage(store: store, artist: artist).environmentObject(store).preferredColorScheme(.dark).tint(PulseTheme.accent)
        }
    }
}

struct PulseArtistPage: View {
    @ObservedObject var store: PulseStore
    let artist: String
    @Environment(\.dismiss) private var dismiss
    @State private var selectedAlbum: PulseArtistAlbum?
    @State private var externalProfile: PulseArtistAudience?
    @State private var relatedNames: [String] = []
    private var playCounts: [String: Int] { Dictionary(store.state.history.map { ($0.id, 1) }, uniquingKeysWith: +) }
    private var artistPlays: Int { let counts = playCounts; return tracks.reduce(0) { $0 + (counts[$1.id] ?? 0) } }
    private var popular: [PulseTrack] { let counts = playCounts; return tracks.sorted { (counts[$0.id] ?? 0) == (counts[$1.id] ?? 0) ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : (counts[$0.id] ?? 0) > (counts[$1.id] ?? 0) } }
    private var similarArtists: [String] {
        let grouped = PulseArtistCatalog.groups(store.tracks)
        let names = PulseArtistCatalog.names(grouped)
        let sourceGenres = Set(tracks.flatMap { $0.genres ?? [] }.map { $0.lowercased() })
        let sourceKey = PulseSearch.key(PulseArtistCatalog.primary(artist))
        return names.filter { PulseSearch.key($0) != sourceKey }.compactMap { name -> (String, Int)? in
            let external = relatedNames.contains { PulseSearch.key($0) == PulseSearch.key(name) }
            let genres = Set((grouped[PulseSearch.key(name)] ?? []).flatMap { $0.genres ?? [] }.map { $0.lowercased() })
            let score = sourceGenres.intersection(genres).count + (external ? 100 : 0)
            return score > 0 ? (name, score) : nil
        }.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }.prefix(10).map { $0.0 }
    }
    private var tracks: [PulseTrack] { PulseArtistCatalog.tracks(for: artist, in: store.tracks) }
    private var albums: [PulseArtistAlbum] { PulseArtistAlbum.make(tracks) }
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    hero
                    HStack(spacing: 12) {
                        Button { play(shuffled: false) } label: {
                            Label("Слушать", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }.buttonStyle(PulsePrimaryButton())
                        Button { play(shuffled: true) } label: {
                            Image(systemName: "shuffle").font(.system(size: 20, weight: .medium)).frame(width: 52, height: 48)
                                .background(PulseTheme.raised, in: RoundedRectangle(cornerRadius: 18))
                        }.buttonStyle(PulseTactileButton(feedback: .shuffle)).accessibilityLabel("Перемешать треки исполнителя")
                    }.disabled(tracks.isEmpty)
                    audience
                    if !tracks.isEmpty {
                        Text("Популярное у тебя").font(PulseTheme.body(24, weight: .bold))
                        PulseArtistTrackList(store: store, tracks: Array(popular.prefix(5)))
                    }
                    if !albums.isEmpty { albumShelf }
                    HStack {
                        Text("Все треки").font(PulseTheme.body(24, weight: .bold))
                        Spacer()
                        Text(PulseLibrary.trackCount(tracks.count)).font(PulseTheme.body(12)).foregroundStyle(PulseTheme.muted)
                    }
                    if tracks.isEmpty {
                        ContentUnavailableView("Треки ещё не добавлены", systemImage: "music.note", description: Text("Музыка исполнителя появится здесь вместе с обновлением медиатеки."))
                    } else {
                        PulseArtistTrackList(store: store, tracks: tracks)
                    }
                    if !similarArtists.isEmpty {
                        VStack(alignment: .leading, spacing: 18) {
                            Text("Похожие исполнители").font(PulseTheme.body(24, weight: .bold))
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 12) {
                                    ForEach(similarArtists, id: \.self) { name in PulseArtistCard(store: store, artist: name, size: 160) }
                                }
                            }
                        }
                    }
                }.padding(24).frame(maxWidth: 960).frame(maxWidth: .infinity)
            }
            .refreshable { await store.refresh() }
            .background(PulseAmbientBackground())
            .navigationTitle("Исполнитель")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
        .environmentObject(store).foregroundStyle(PulseTheme.text)
        .pulseEdgeBack()
        .task(id: artist) {
            async let audience = PulseArtistAudience.load(artist)
            async let related = PulseArtistPhotoCache.shared.related(artist)
            externalProfile = await audience
            relatedNames = await related
        }
        .pulsePage(item: $selectedAlbum) { album in
            PulseArtistAlbumPage(store: store, artist: artist, album: album).environmentObject(store).preferredColorScheme(.dark).tint(PulseTheme.accent)
        }
        #if os(macOS)
        .frame(minWidth: 640, idealWidth: 780, minHeight: 620, idealHeight: 780)
        #endif
    }
    private var audience: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(artistPlays.formatted()) прослушиваний у тебя в Pulse").font(PulseTheme.body(15, weight: .semibold))
            ForEach(["spotify", "yandex"], id: \.self) { source in
                let metric = externalProfile?.providers.first { $0.provider == source }
                HStack {
                    Text(source == "spotify" ? "Spotify" : "Яндекс Музыка").font(PulseTheme.body(14, weight: .medium))
                    Spacer()
                    if let count = metric?.monthlyListeners {
                        Text("\(metric?.approximate == true ? "≈" : "")\(count.formatted()) слушателей / месяц").font(PulseTheme.body(12)).foregroundStyle(PulseTheme.muted)
                    } else {
                        Text("Данные недоступны").font(PulseTheme.body(12)).foregroundStyle(PulseTheme.muted)
                    }
                    if let value = metric?.url, let url = URL(string: value), url.scheme == "https" {
                        Link(destination: url) { Image(systemName: "arrow.up.right") }.accessibilityLabel("Открыть источник статистики")
                    }
                }
            }
            Text("Внешние показатели относятся к площадкам и не складываются с Pulse.").font(PulseTheme.body(11)).foregroundStyle(PulseTheme.muted)
        }.padding(18).background(PulseTheme.panel, in: RoundedRectangle(cornerRadius: 20))
    }
    private var hero: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottomLeading) {
                PulseTheme.panel
                PulseArtistPortrait(artist: artist, tracks: tracks, size: max(360, geometry.size.width), circular: false)
                    .opacity(0.82).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.top, -20).padding(.trailing, -18)
                LinearGradient(colors: [PulseTheme.background.opacity(0.04), PulseTheme.background.opacity(0.55), PulseTheme.background.opacity(0.96)], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Исполнитель").font(PulseTheme.body(13, weight: .medium)).foregroundStyle(PulseTheme.muted)
                    Text(artist).font(PulseTheme.display(40)).lineLimit(3).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
                    Text(PulseLibrary.trackCount(tracks.count)).font(PulseTheme.body(14)).foregroundStyle(PulseTheme.muted)
                }.padding(26)
            }.clipShape(RoundedRectangle(cornerRadius: 30))
        }.frame(height: 320)
    }
    private var albumShelf: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Альбомы и релизы").font(PulseTheme.body(24, weight: .bold))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 18) {
                    ForEach(albums) { album in
                        Button { selectedAlbum = album } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                PulseArtworkView(track: album.tracks.first, size: 148, radius: 20)
                                Text(album.name).font(PulseTheme.body(14, weight: .semibold)).foregroundStyle(PulseTheme.text).lineLimit(2)
                                Text(PulseLibrary.trackCount(album.tracks.count)).font(PulseTheme.body(12)).foregroundStyle(PulseTheme.muted)
                            }.frame(width: 148, alignment: .leading)
                        }.buttonStyle(PulseTactileButton()).accessibilityLabel("Альбом \(album.name)")
                    }
                }.padding(.vertical, 2)
            }
        }
    }
    private func play(shuffled: Bool) {
        guard let first = shuffled ? tracks.randomElement() : tracks.first else { return }
        store.shuffle = shuffled
        store.play(first, within: tracks)
    }
}

struct PulseArtistAlbum: Identifiable {
    let id: String
    let name: String
    let tracks: [PulseTrack]
    static func make(_ tracks: [PulseTrack]) -> [PulseArtistAlbum] {
        let unknown = Set(["unknown", "unknown album", "неизвестный альбом", "без альбома"])
        let known = tracks.filter { track in
            guard let album = track.album else { return false }
            let key = PulseSearch.key(album)
            return !key.isEmpty && !unknown.contains(key)
        }
        return Dictionary(grouping: known, by: { PulseSearch.key($0.album ?? "") }).map { key, values in
            PulseArtistAlbum(id: key, name: values.first?.album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? key, tracks: values)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

private struct PulseArtistTrackList: View {
    @ObservedObject var store: PulseStore
    let tracks: [PulseTrack]
    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                PulseTrackRow(track: track, index: index + 1) { store.play(track, within: tracks) }
                Rectangle().fill(PulseTheme.line).frame(height: 1).padding(.leading, 72)
            }
        }
    }
}

struct PulseArtistAlbumPage: View {
    @ObservedObject var store: PulseStore
    let artist: String
    let album: PulseArtistAlbum
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    PulseArtworkView(track: album.tracks.first, size: 220, radius: 28).frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(album.name).font(PulseTheme.display(30)).lineLimit(3)
                        Text(artist).font(PulseTheme.body(16, weight: .medium)).foregroundStyle(PulseTheme.muted)
                        Text(PulseLibrary.trackCount(album.tracks.count)).font(PulseTheme.body(12)).foregroundStyle(PulseTheme.muted)
                    }
                    Button {
                        if let first = album.tracks.first { store.shuffle = false; store.play(first, within: album.tracks) }
                    } label: { Label("Слушать релиз", systemImage: "play.fill") }.buttonStyle(PulsePrimaryButton())
                    PulseArtistTrackList(store: store, tracks: album.tracks)
                }.padding(24).frame(maxWidth: 780).frame(maxWidth: .infinity)
            }.background(PulseAmbientBackground()).navigationTitle("Релиз")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }.foregroundStyle(PulseTheme.text)
        #if os(macOS)
        .frame(minWidth: 600, idealWidth: 700, minHeight: 620, idealHeight: 760)
        #endif
    }
}


actor PulseArtistPhotoCache {
    static let shared = PulseArtistPhotoCache()
    private let images = NSCache<NSString, CGImage>()
    init() { images.totalCostLimit = 24 * 1024 * 1024 }
    private struct Result: Decodable { let data: [Artist] }
    private struct Artist: Decodable { let name: String; let picture_xl: String? }
    func image(_ name: String) async -> CGImage? {
        let primary = PulseArtistCatalog.primary(name), key = PulseSearch.key(primary)
        if let image = images.object(forKey: key as NSString) { return image }
        var components = URLComponents(string: "https://api.deezer.com/search/artist")!
        components.queryItems = [URLQueryItem(name: "q", value: primary), URLQueryItem(name: "limit", value: "5")]
        guard let url = components.url else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 12))
            guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 1024 * 1024 else { return nil }
            let result = try JSONDecoder().decode(Result.self, from: data)
            guard let found = result.data.first(where: { PulseSearch.key($0.name) == key }),
                  let value = found.picture_xl, let photoURL = URL(string: value), photoURL.scheme == "https" else { return nil }
            let (bytes, photoResponse) = try await URLSession.shared.data(for: URLRequest(url: photoURL, timeoutInterval: 12))
            guard (photoResponse as? HTTPURLResponse)?.statusCode == 200, bytes.count <= 8 * 1024 * 1024,
                  let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1024] as CFDictionary) else { return nil }
            images.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height)
            return image
        } catch { return nil }
    }
}

struct PulseArtistAudience: Decodable {
    struct Provider: Decodable { let provider: String; let url: String; let monthlyListeners: Int?; let approximate: Bool? }
    let providers: [Provider]
    static func load(_ artist: String) async -> Self? {
        var components = URLComponents(url: PulseAPI.base.appendingPathComponent("api/artists/profile"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "artist", value: PulseArtistCatalog.primary(artist))]
        guard let url = components.url else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 22))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try JSONDecoder().decode(Self.self, from: data)
        } catch { return nil }
    }
}

extension PulseArtistPhotoCache {
    func related(_ artist: String) async -> [String] {
        var components = URLComponents(string: "https://api.deezer.com/search/artist")!
        components.queryItems = [URLQueryItem(name: "q", value: PulseArtistCatalog.primary(artist)), URLQueryItem(name: "limit", value: "5")]
        struct Search: Decodable { struct Artist: Decodable { let id: Int; let name: String }; let data: [Artist] }
        guard let url = components.url else { return [] }
        do {
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 8))
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let found = try JSONDecoder().decode(Search.self, from: data).data.first(where: { PulseSearch.key($0.name) == PulseSearch.key(PulseArtistCatalog.primary(artist)) }),
                  let relatedURL = URL(string: "https://api.deezer.com/artist/\(found.id)/related?limit=20") else { return [] }
            let (related, _) = try await URLSession.shared.data(for: URLRequest(url: relatedURL, timeoutInterval: 8))
            return try JSONDecoder().decode(Search.self, from: related).data.map(\.name)
        } catch { return [] }
    }
}
