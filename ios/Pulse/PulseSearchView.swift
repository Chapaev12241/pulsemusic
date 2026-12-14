import SwiftUI

enum PulseSearch {
    static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ru_RU"))
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    static func matches(_ text: String, query: String) -> Bool {
        let haystack = key(text)
        return key(query).split(separator: " ").allSatisfy { haystack.contains($0) }
    }
}

private actor SearchCatalog {
    private var revision = -1
    private var entries: [(PulseTrack,String)] = []
    private var groups: [String:[PulseTrack]] = [:]
    private var names: [String] = []
    func find(_ source: [PulseTrack], revision next: Int, query: String) -> ([PulseTrack],[String],[String:[PulseTrack]]) {
        if next != revision {
            entries = source.map { ($0, PulseSearch.key($0.title + " " + $0.artist + " " + ($0.album ?? ""))) }
            groups = Dictionary(grouping: source) { PulseSearch.key(PulseArtistCatalog.primary($0.artist)) }
            names = PulseArtistCatalog.names(in: source)
            revision = next
        }
        let words = PulseSearch.key(query).split(separator: " ").map(String.init)
        if words.isEmpty { return (source,names,groups) }
        let hits = entries.compactMap { track, key in words.allSatisfy { key.contains($0) } ? track : nil }
        return (hits,names.filter { PulseSearch.matches($0,query: query) },groups)
    }
}

struct PulseSearchView: View {
    @ObservedObject var store: PulseStore
    @Environment(\.pulseReducedMotion) private var reducedMotion
    @State private var query = ""
    @FocusState private var focused: Bool
    @State private var catalog = SearchCatalog()
    @State private var tracks: [PulseTrack] = []
    @State private var artists: [String] = []
    @State private var groups: [String:[PulseTrack]] = [:]
    @State private var filter = "Все"
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Поиск").font(PulseTheme.display(36))

                }
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").foregroundStyle(PulseTheme.accent)
                    TextField("Трек, исполнитель, альбом", text: $query).font(PulseTheme.body(16)).textFieldStyle(.plain).focused($focused)
                        #if os(iOS)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                        #endif
                        .onSubmit { focused = false }
                    if !query.isEmpty {
                        Button { query = ""; focused = true } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(PulseTactileButton()).accessibilityLabel("Очистить поиск")
                    }
                }.padding(16).background(PulseTheme.raised, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(focused ? PulseTheme.accent.opacity(0.55) : PulseTheme.line))
                    .animation(reducedMotion ? nil : .easeOut(duration: 0.18), value: focused)
                HStack(spacing: 8) {
                    ForEach(["Все","Треки","Артисты"], id: \.self) { label in
                        Button { filter = label } label: {
                            Text(label).font(PulseTheme.body(14,weight: .semibold)).padding(.horizontal,15).padding(.vertical,10)
                                .foregroundStyle(filter == label ? Color.black : Color.white)
                                .background(filter == label ? PulseTheme.accent : PulseTheme.panel,in: Capsule())
                        }.buttonStyle(PulseTactileButton())
                    }
                }
                if filter == "Артисты" && artists.isEmpty { Text("Исполнителей не найдено").foregroundStyle(PulseTheme.muted) }
                if filter != "Треки" && !artists.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(query.isEmpty ? "Исполнители" : "Найденные исполнители").font(PulseTheme.body(24, weight: .bold))
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 12) {
                                ForEach(artists, id: \.self) { name in
                                    PulseArtistCard(store: store, artist: name, size: 128, onOpen: { focused = false }, indexedTracks: groups[PulseSearch.key(name)])
                                }
                            }.padding(.vertical, 2)
                        }
                    }
                }
                if filter != "Артисты" {
                HStack {
                    Text(query.isEmpty ? "Вся музыка" : "Треки").font(PulseTheme.body(24, weight: .bold))
                    Spacer()
                    Text(PulseLibrary.trackCount(tracks.count)).font(PulseTheme.body(12)).foregroundStyle(PulseTheme.muted)
                }
                if tracks.isEmpty {
                    ContentUnavailableView("Ничего не найдено", systemImage: "magnifyingglass", description: Text("Попробуй другое название или имя исполнителя."))
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                            PulseTrackRow(track: track, index: index + 1) { focused = false; store.play(track, within: tracks) }
                            Rectangle().fill(PulseTheme.line).frame(height: 1).padding(.leading, 70)
                        }
                    }
                }
                }
            }.padding(18).frame(maxWidth: 1120).frame(maxWidth: .infinity)
        }
        .task(id: "\(store.libraryRevision):\(query)") {
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 160_000_000) }
            guard !Task.isCancelled else { return }
            let result = await catalog.find(store.tracks, revision: store.libraryRevision, query: query)
            guard !Task.isCancelled else { return }
            tracks = result.0
            artists = result.1
            groups = result.2
        }
        .refreshable { await store.refresh() }
        #if os(iOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
    }
}
