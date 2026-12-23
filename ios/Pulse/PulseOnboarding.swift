import SwiftUI

struct PulseLaunchView: View {
    @EnvironmentObject private var store: PulseStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var loaded = false
    @State private var intro = true
    @State private var selected = Set<String>()
    @State private var query = ""
    @State private var finishedOwner = ""
    private var owner: String { store.user?.id ?? "" }
    private var preferenceKey: String { "pulse_seed_artists_" + owner }
    private var needsArtists: Bool {
        !owner.isEmpty && finishedOwner != owner && UserDefaults.standard.stringArray(forKey: preferenceKey) == nil
    }
    private struct Choice { let name: String; let track: PulseTrack }
    private var artists: [Choice] {
        let groups = PulseArtistCatalog.groups(store.tracks)
        return PulseArtistCatalog.names(groups).compactMap { name in
            guard query.isEmpty || name.localizedCaseInsensitiveContains(query),
                  let track = groups[PulseSearch.key(name)]?.first else { return nil }
            return Choice(name: name, track: track)
        }
    }
    var body: some View {
        ZStack {
            if intro {
                PulseWelcomeAnimation().transition(.opacity)
            } else if !loaded {
                ProgressView().tint(.white)
            } else if !store.signedIn {
                PulseLoginView(store: store).transition(.opacity)
            } else if needsArtists {
                artistSelection.transition(.opacity)
            } else {
                PulseRootView().transition(.opacity)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: intro)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: store.signedIn)
        .task {
            // Restore the existing session before deciding whether sign-in is necessary.
            async let restore: Void = store.start()
            if !UserDefaults.standard.bool(forKey: "pulse_welcome_seen") {
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 150 : 1600))
                UserDefaults.standard.set(true, forKey: "pulse_welcome_seen")
            }
            intro = false
            await restore
            loaded = true
            await store.pollUpdates()
        }
    }
    private var artistSelection: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Кого слушаем?").font(PulseTheme.display(34)).minimumScaleFactor(0.7)
            Text("Выбери любимых исполнителей — с них начнётся твоя волна.")
                .font(PulseTheme.body(15)).foregroundStyle(PulseTheme.muted)
            TextField("Найти исполнителя", text: $query).textFieldStyle(.plain)
                .padding(16).background(PulseTheme.panel, in: Capsule())
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 95), spacing: 18)], spacing: 22) {
                    ForEach(artists, id: \.name) { choice in
                        Button {
                            if selected.contains(choice.name) { selected.remove(choice.name) }
                            else { selected.insert(choice.name) }
                        } label: {
                            VStack(spacing: 9) {
                                PulseArtworkView(track: choice.track, size: 90, radius: 45)
                                    .overlay { Circle().stroke(selected.contains(choice.name) ? PulseTheme.accent : .clear, lineWidth: 3) }
                                    .overlay(alignment: .bottomTrailing) {
                                        if selected.contains(choice.name) { Image(systemName: "checkmark.circle.fill").foregroundStyle(PulseTheme.accent).background(.black, in: Circle()) }
                                    }
                                Text(choice.name).font(PulseTheme.body(12, weight: .semibold)).lineLimit(2)
                            }.frame(maxWidth: .infinity)
                        }.buttonStyle(PulseTactileButton()).accessibilityAddTraits(selected.contains(choice.name) ? [.isSelected] : [])
                    }
                }.padding(.top, 8)
                if artists.isEmpty { Text(store.tracks.isEmpty ? "Загружаем исполнителей…" : "Исполнитель не найден").foregroundStyle(PulseTheme.muted) }
            }
            Button(selected.isEmpty ? "Продолжить" : "Начать мою волну · \(selected.count)") {
                UserDefaults.standard.set(Array(selected).sorted(), forKey: preferenceKey)
                finishedOwner = owner
                if !selected.isEmpty { store.playWave() }
            }.buttonStyle(PulsePrimaryButton()).frame(maxWidth: .infinity)
        }.padding(24).frame(maxWidth: 640).frame(maxWidth: .infinity)
    }
}

private struct PulseWelcomeAnimation: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black
                Ellipse().fill(Color.purple.opacity(0.7)).frame(width: 350, height: 480)
                    .blur(radius: 70).offset(x: revealed ? 90 : -180, y: revealed ? -80 : 200)
                Ellipse().fill(PulseTheme.accent.opacity(0.6)).frame(width: 330, height: 330)
                    .blur(radius: 80).offset(x: revealed ? -100 : 150, y: revealed ? 180 : -200)
                Text("Pulse").font(PulseTheme.heading(72)).foregroundStyle(.white)
                    .scaleEffect(revealed || reduceMotion ? 1 : 0.85)
                    .opacity(revealed || reduceMotion ? 1 : 0)
            }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
        }.ignoresSafeArea().accessibilityLabel("Pulse")
            .onAppear { withAnimation(reduceMotion ? nil : .easeInOut(duration: 1.4)) { revealed = true } }
    }
}
