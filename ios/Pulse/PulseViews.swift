import SwiftUI
import UniformTypeIdentifiers

struct PulseRootView: View {
    @EnvironmentObject private var store: PulseStore
    @Environment(\.pulseReducedMotion) private var systemReducedMotion
    @AppStorage("pulse_reduce_motion") private var appReducedMotion = false
    @State private var collection: PulseCollection = .home
    @State private var showAccount = false
    @State private var importing = false
    @Namespace private var tabAnimation
    private var visibleTracks: [PulseTrack] {
        let values: [PulseTrack]
        switch collection {
        case .search, .vibe, .dj, .settings: values = []
        case .home, .catalog: values = store.tracks
        case .library: values = store.tracks.filter { store.ownedIDs.contains($0.id) }
        case .liked: values = PulseLibrary.ordered(store.state.liked, in: store.tracks)
        case .history: values = PulseLibrary.ordered(store.state.history.map(\.id), in: store.tracks)
        case .playlists: values = []
        }
        return values
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                #if os(macOS)
                sidebar.frame(width: 232)
                Rectangle().fill(PulseTheme.line).frame(width: 1)
                #endif
                VStack(spacing: 0) {
                    header
                    if collection == .search { PulseSearchView(store: store) }
                    else if collection == .vibe { PulseVibeView(store: store) }
                    else if collection == .dj { PulseDJView(store: store) }
                    else if collection == .playlists { PulsePlaylistsView(store: store) }
                    else if collection == .settings { PulseSettingsView(store: store) }
                    else { ScrollView {
                        LazyVStack(alignment: .leading, spacing: 26) {
                            if collection == .home {
                                PulseHomeView(select: select, play: { items in if let first = items.first { store.play(first, within: items) } })
                            } else {
                                collectionHeader
                                if [.library, .liked, .history].contains(collection) { libraryFilters }
                                if visibleTracks.isEmpty { emptyState }
                                else { trackList }
                            }
                            if store.uploading { syncStatus }
                        }
                        .padding(.horizontal, contentPadding).padding(.top, 10).padding(.bottom, 24)
                    }
                    .refreshable { await store.refresh() }
                    }
                }
            }
            #if os(macOS)
            Rectangle().fill(PulseTheme.line).frame(height: 1)
            #endif
            VStack(spacing: 0) {
                PulsePlayerBar(store: store)
            #if os(iOS)
                mobileNavigation
            #endif
            }
        }
        .animation(systemReducedMotion || appReducedMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: collection)
        .background(PulseAmbientBackground()).foregroundStyle(PulseTheme.text).font(PulseTheme.body(15))
        #if os(macOS)
        .frame(minWidth: 840, minHeight: 580)
        #endif
        .sheet(isPresented: $showAccount) { PulseAccountView().environmentObject(store).tint(PulseTheme.accent).preferredColorScheme(.dark) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .data], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): Task { await store.importFiles(urls) }
            case .failure(let error): store.error = error.localizedDescription
            }
        }
        .alert("Скачивание", isPresented: Binding(get: { store.downloads.error != nil }, set: { if !$0 { store.downloads.error = nil } })) { Button("Понятно") { store.downloads.error = nil } } message: { Text(store.downloads.error ?? "") }
        .alert("Pulse", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("Понятно") { store.error = nil }
        } message: { Text(store.error ?? "") }

    }
    private var contentPadding: CGFloat {
        #if os(macOS)
        return 36
        #else
        return 22
        #endif
    }
    private func select(_ next: PulseCollection) { collection = next }
    private func importMusic() { if store.signedIn { importing = true } else { showAccount = true } }
    private var header: some View {
        HStack(spacing: 12) {
            #if os(iOS)
            Text("Pulse").font(PulseTheme.heading(32))
            #else
            Text(collection.title).font(PulseTheme.body(16, weight: .medium)).foregroundStyle(PulseTheme.muted)
            #endif
            Spacer()
            Button { Task { await store.refresh() } } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(PulseIconButton()).disabled(store.syncing).help("Обновить медиатеку")
            PulseAccountBadge(social: store.social, fallbackName: store.user?.name, action: { showAccount = true }, compact: true)
        }.padding(.horizontal, 18).padding(.vertical, 10)
            .background(.ultraThinMaterial.opacity(0.55), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.07), lineWidth: 0.5) }
            .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 8)
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text("Pulse").font(PulseTheme.heading(46)).padding(.horizontal, 14).padding(.top, 14)
            ScrollView(.vertical) { VStack(spacing: 6) {
                ForEach([PulseCollection.home, .search, .playlists, .dj, .settings]) { item in
                    Button { select(item) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.symbol).font(PulseTheme.body(17)).frame(width: 22)
                            Text(item.title).font(.system(size: 13, weight: collection == item ? .semibold : .regular))
                            Spacer()
                            if item == .liked && !store.state.liked.isEmpty { Text("\(store.state.liked.count)").font(.caption2).foregroundStyle(PulseTheme.muted) }
                        }
                        .foregroundStyle(collection == item ? PulseTheme.accent : PulseTheme.muted).padding(.horizontal, 14).frame(height: 45)
                        .background(collection == item ? PulseTheme.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 14))
                        
                    }.buttonStyle(PulseTactileButton())
                }
            } }.scrollIndicators(.hidden)
            VStack(alignment: .leading, spacing: 12) {
                Button(action: importMusic) { Label(store.uploading ? "Загружаем…" : "Добавить музыку", systemImage: "plus").frame(maxWidth: .infinity) }.buttonStyle(PulsePrimaryButton()).disabled(store.uploading)
                HStack(spacing: 8) {
                    Image(systemName: "cloud").foregroundStyle(PulseTheme.accent)
                    Text("Музыка всегда рядом").font(PulseTheme.body(12)).foregroundStyle(PulseTheme.muted)
                }
            }.padding(.horizontal, 8)
            PulseAccountBadge(social: store.social, fallbackName: store.user?.name, action: { showAccount = true })
                .padding(12).pulseGlass(cornerRadius: 14)
        }.padding(16)
    }
    private var mobileNavigation: some View {
        HStack(spacing: 0) {
            ForEach([PulseCollection.home, .search, .playlists]) { item in
                Button { select(item) } label: {
                    VStack(spacing: 5) {
                        Image(systemName: item.symbol).font(PulseTheme.body(19))
                        Text(item.title).font(PulseTheme.body(11, weight: .medium))
                    }.frame(maxWidth: .infinity).frame(height: 54).foregroundStyle(collection == item ? .white : PulseTheme.muted)
                        .background {
                            if collection == item { Capsule().fill(PulseTheme.accent.opacity(0.22)).overlay(Capsule().strokeBorder(.white.opacity(0.12))).matchedGeometryEffect(id: "selected-tab", in: tabAnimation) }
                        }
                }.buttonStyle(PulseTactileButton())
            }
        }.padding(6).pulseGlass(cornerRadius: 30, style: .chrome).padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 6)
    }
    private var collectionHeader: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(collection.title).font(PulseTheme.display(40))
                Text("\(visibleTracks.count) треков").font(PulseTheme.body(12)).foregroundStyle(PulseTheme.muted)
            }
            Spacer()
            Button(action: importMusic) { Image(systemName: "plus").frame(width: 38, height: 38) }.buttonStyle(PulseTactileButton()).accessibilityLabel("Добавить музыку")
        }
    }
    private var libraryFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                ForEach([PulseCollection.library, .liked, .history]) { item in
                    Button { select(item) } label: {
                        Text(item == .library ? "Загрузки" : item.title).font(PulseTheme.body(11)).padding(.horizontal, 16).padding(.vertical, 10)
                            .foregroundStyle(collection == item ? Color.black : PulseTheme.muted)
                            .background(collection == item ? Color.white : PulseTheme.raised, in: Capsule())
                    }.buttonStyle(PulseTactileButton())
                }
            }
        }
    }
    private var trackList: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(visibleTracks.enumerated()), id: \.element.id) { index, track in
                PulseTrackRow(track: track, index: index + 1) { store.play(track, within: visibleTracks) }
                Rectangle().fill(PulseTheme.line).frame(height: 1).padding(.leading, 70)
            }
        }
    }
    private var emptyState: some View {
        VStack(spacing: 15) {
            Image(systemName: collection.symbol).font(PulseTheme.body(40)).foregroundStyle(PulseTheme.accent)
            Text(!store.signedIn && collection != .catalog ? "Сохрани свою музыку" : "Пока ничего нет").font(.title3.bold())
            Text(!store.signedIn && collection != .catalog ? "Войди с аккаунтом сайта — и твоя медиатека будет здесь." : "Добавь треки или попробуй другой запрос.").font(.callout).foregroundStyle(PulseTheme.muted).multilineTextAlignment(.center)
            if !store.signedIn { Button("Войти в Pulse") { showAccount = true }.buttonStyle(PulsePrimaryButton()) }
        }.frame(maxWidth: .infinity).padding(.vertical, 64).padding(.horizontal, 24).pulseGlass(cornerRadius: 22)
    }
    private var syncStatus: some View {
        HStack(spacing: 7) {
            if store.syncing || store.uploading { ProgressView().controlSize(.small) }
            else { Circle().fill(PulseTheme.accent.opacity(0.8)).frame(width: 5, height: 5) }
            Text(store.uploading ? store.uploadStatus : store.syncing ? "Обновляем медиатеку…" : "Медиатека в облаке · \(store.tracks.count) треков")
            Spacer()
            if let date = store.lastSync { Text(date, style: .time) }
        }.font(PulseTheme.body(10)).foregroundStyle(PulseTheme.muted)
    }
}

struct PulseHomeView: View {
    @EnvironmentObject private var store: PulseStore
    let select: (PulseCollection) -> Void
    let play: ([PulseTrack]) -> Void
    @State private var selectedCollection: PulseMusicCollection?
    @State private var showingYearRecap = false
    private var collections: [PulseMusicCollection] { PulseMusicCollection.make(store.tracks) }
    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            PulseHero(count: store.tracks.count) { store.playWave() }
            PulseYearRecapEntry { showingYearRecap = true }
            Button { select(.dj) } label: {
                HStack(spacing: 18) {
                    Image(systemName: "waveform").font(PulseTheme.body(24)).foregroundStyle(PulseTheme.accent)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("DJ-микс").font(PulseTheme.body(17, weight: .semibold))
                        Text("В одном ритме с тобой").font(PulseTheme.body(12)).foregroundStyle(PulseTheme.muted)
                    }
                    Spacer(); Image(systemName: "arrow.up.right").foregroundStyle(PulseTheme.accent)
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(PulseTheme.panel, in: RoundedRectangle(cornerRadius: 22))
            }.buttonStyle(PulseTactileButton())
            sectionTitle("Коллекции", subtitle: "") { select(.catalog) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 230), spacing: 18)], alignment: .leading, spacing: 24) {
                ForEach(collections) { collection in
                    if collection.id.hasPrefix("artist-") {
                        PulseArtistCard(store: store, artist: collection.name, size: 150).frame(maxWidth: .infinity)
                    } else {
                        Button { selectedCollection = collection } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                GeometryReader { proxy in PulseArtworkView(track: collection.tracks.first, size: proxy.size.width, radius: 16) }.aspectRatio(1, contentMode: .fit)
                                Text(collection.name).font(PulseTheme.body(16, weight: .semibold)).lineLimit(2)
                                Text(collection.caption).font(PulseTheme.body(13)).foregroundStyle(PulseTheme.muted)
                            }
                        }.buttonStyle(PulseTactileButton())
                    }
                }
            }
            sectionTitle("Слушай сейчас", subtitle: "") { select(.catalog) }
            LazyVStack(spacing: 0) {
                ForEach(Array(store.tracks.prefix(6).enumerated()), id: \.element.id) { index, track in
                    PulseTrackRow(track: track, index: index + 1) { store.play(track, within: store.tracks) }
                    Rectangle().fill(PulseTheme.line).frame(height: 1).padding(.leading, 70)
                }
            }.padding(.top, -18)
        }.sheet(isPresented: $showingYearRecap) { PulseYearRecapView(store: store) }
        .sheet(item: $selectedCollection) { PulseCollectionPage(store: store, collection: $0).preferredColorScheme(.dark).tint(PulseTheme.accent) }
    }
    private func sectionTitle(_ title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(PulseTheme.display(25))
                
            }
            Spacer()
            Button(action: action) { Image(systemName: "arrow.up.right").font(PulseTheme.body(15)).frame(width: 34, height: 34).background(PulseTheme.raised, in: Circle()) }.buttonStyle(PulseTactileButton()).accessibilityLabel("Вся музыка")
        }
    }
}

struct PulseHero: View {
    @EnvironmentObject private var store: PulseStore
    let count: Int
    let play: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Твоя волна").font(PulseTheme.display(titleSize)).tracking(-1.2)
                    .lineLimit(2).minimumScaleFactor(0.8)
                Text("Музыка под твой ритм.").font(PulseTheme.body(14)).foregroundStyle(PulseTheme.muted)
                Button(action: play) {
                    HStack(spacing: 10) { Image(systemName: "play.fill"); Text("Слушать") }
                }.buttonStyle(PulsePrimaryButton()).disabled(count == 0).padding(.top, 8)
            }.frame(maxWidth: .infinity, alignment: .leading)
            PulseReactiveVinyl(playback: store.playback, beat: store.beat)
                .frame(width: vinylSize, height: vinylSize).accessibilityHidden(true)
        }
        .padding(heroPadding).frame(maxWidth: .infinity, minHeight: heroHeight, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 28).fill(PulseTheme.panel)
                .overlay {
                    RadialGradient(colors: [PulseTheme.accent.opacity(0.15), .clear], center: .trailing, startRadius: 0, endRadius: 330)
                }.clipShape(RoundedRectangle(cornerRadius: 28))
        }.overlay(PulseGlassRim(radius: 28, tracksMotion: true))
    }
    private var titleSize: CGFloat {
        #if os(macOS)
        return 54
        #else
        return 34
        #endif
    }
    private var vinylSize: CGFloat {
        #if os(macOS)
        return 180
        #else
        return 92
        #endif
    }
    private var heroPadding: CGFloat {
        #if os(macOS)
        return 36
        #else
        return 24
        #endif
    }
    private var heroHeight: CGFloat {
        #if os(macOS)
        return 260
        #else
        return 228
        #endif
    }
}
struct PulseReactiveVinyl: View {
    @ObservedObject var playback: PulsePlayback
    @ObservedObject var beat: PulseBeat
    @Environment(\.pulseReducedMotion) private var reducedMotion
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: playback.paused || playback.buffering || reducedMotion || scenePhase != .active)) { _ in
            let level = reducedMotion || playback.paused || playback.buffering ? 0 : beat.strength
            PulseVinyl()
                .rotationEffect(.degrees(reducedMotion ? -18 : -18 + playback.interpolatedTime * 30))
                .scaleEffect(1 + level * 0.11)
                .shadow(color: PulseTheme.accent.opacity(level * 0.45), radius: 8 + level * 28)
        }
    }
}
struct PulseVinyl: View {
    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size.width
            ZStack {
                Circle().fill(Color(red: 0.055, green: 0.055, blue: 0.070))
                ForEach(0..<18) { ring in Circle().stroke(Color.white.opacity(ring % 3 == 0 ? 0.07 : 0.025), lineWidth: 1).padding(CGFloat(ring) * size / 48 + 4) }
                Circle().fill(PulseTheme.gradient).frame(width: size * 0.38, height: size * 0.38)
                Text("P").font(PulseTheme.heading(size * 0.29)).foregroundStyle(Color.black.opacity(0.85)).offset(y: size * 0.015)
            }.overlay(Circle().stroke(Color.white.opacity(0.08)))
        }
    }
}
struct PulseTrackCard: View {
    @EnvironmentObject private var store: PulseStore
    let track: PulseTrack
    let play: () -> Void
    @State private var hover = false
    @Environment(\.pulseReducedMotion) private var reducedMotion
    var body: some View {
        Button(action: play) {
            VStack(alignment: .leading, spacing: 10) {
                PulseArtworkView(track: track, size: 150, radius: 12)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "play.fill").font(PulseTheme.body(15)).foregroundStyle(.black).frame(width: 36, height: 36).background(PulseTheme.gradient, in: Circle()).padding(8).opacity(hover ? 1 : 0.8)
                    }
                Text(track.title).font(PulseTheme.body(15, weight: .semibold)).lineLimit(1)
                Text(track.artist).font(PulseTheme.body(13)).foregroundStyle(PulseTheme.muted).lineLimit(1)
            }.frame(width: 150, alignment: .leading).padding(12).pulseGlass(cornerRadius: 20)
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(hover ? PulseTheme.accent.opacity(0.45) : PulseTheme.line))
        }.buttonStyle(PulseTactileButton()).scaleEffect(hover && !reducedMotion ? 1.015 : 1).animation(reducedMotion ? nil : .easeOut(duration: 0.18), value: hover).onHover { hover = $0 }.contextMenu { PulseTrackActions(track: track) }
    }
}
struct PulseTrackRow: View {
    @EnvironmentObject private var store: PulseStore
    let track: PulseTrack
    let index: Int
    let play: () -> Void
    @State private var hover = false
    private var playing: Bool { store.currentID == track.id && !store.paused }
    var body: some View {
        HStack(spacing: 12) {
            #if os(macOS)
            Group {
                if playing { Image(systemName: "waveform").foregroundStyle(PulseTheme.accent) }
                else { Text(String(format: "%02d", index)).foregroundStyle(PulseTheme.muted) }
            }.font(PulseTheme.body(11).monospacedDigit()).frame(width: 22)
            #endif
            Button(action: play) {
                HStack(spacing: 12) {
                    PulseArtworkView(track: track, size: 50, radius: 12)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(track.title).font(PulseTheme.body(15, weight: .medium)).foregroundStyle(playing ? PulseTheme.accent : .white).lineLimit(1)
                        Text(track.artist).font(PulseTheme.body(13)).foregroundStyle(PulseTheme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(PulseTactileButton()).accessibilityLabel("Воспроизвести \(track.title), \(track.artist)")
            #if os(macOS)
            Text(track.album ?? "").font(PulseTheme.body(12)).foregroundStyle(PulseTheme.muted).lineLimit(1).frame(maxWidth: 180, alignment: .leading)
            #endif
            PulseHeartButton(store: store, track: track)
            Menu { PulseTrackActions(track: track) } label: { Image(systemName: "ellipsis").foregroundStyle(PulseTheme.muted).frame(width: 44, height: 44) }.fixedSize()
                #if os(macOS)
                .menuStyle(.borderlessButton)
                #endif
        }
        .padding(.horizontal, 10).padding(.vertical, 9).background(hover || playing ? PulseTheme.raised.opacity(0.7) : .clear, in: RoundedRectangle(cornerRadius: 12))
        .onHover { hover = $0 }.contextMenu { PulseTrackActions(track: track) }
    }
}
struct PulseTrackActions: View {
    @EnvironmentObject private var store: PulseStore
    let track: PulseTrack
    var body: some View {
        PulseDownloadAction(track: track, downloads: store.downloads)
        Button(store.state.liked.contains(track.id) ? "Убрать из избранного" : "В избранное", systemImage: "heart") { store.like(track) }
        if !store.state.playlists.isEmpty {
            Menu("Добавить в плейлист") { ForEach(store.state.playlists) { playlist in Button(playlist.name) { store.add(track, to: playlist) } } }
        }
    }
}
