import SwiftUI
import CryptoKit
import AVFoundation
import Combine

@MainActor
final class PulseStore: ObservableObject {
    @Published var user: PulseUser?
    @Published var tracks: [PulseTrack] = [] { didSet { libraryRevision &+= 1; trackIndex = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) } }
    private(set) var libraryRevision = 0
    func orderedTracks(_ ids: [String]) -> [PulseTrack] {
        var seen = Set<String>()
        return ids.compactMap { seen.insert($0).inserted ? trackIndex[$0] : nil }
    }
    private var trackIndex: [String: PulseTrack] = [:]
    @Published var ownedIDs = Set<String>()
    @Published var state = PulseLibraryState()
    @Published var error: String?
    @Published var syncing = false
    @Published var authenticating = false
    @Published var uploading = false
    @Published var uploadStatus = ""
    @Published var lastSync: Date?
    @Published var currentID = ""
    @Published var paused = true
    let playback = PulsePlayback()
    let social = PulseSocialStore()
    let equalizer = PulseEqualizerSettings()
    let beat = PulseBeat()
    #if os(iOS)
    private lazy var musicMotor = PulseMusicFeedback()
    @Published var musicFeedback = UserDefaults.standard.bool(forKey: "pulse_music_feedback") {
        didSet { UserDefaults.standard.set(musicFeedback, forKey: "pulse_music_feedback") }
    }
    #endif
    let djLibrary = PulseDJStore()
    let ai = PulseAIStore()
    let downloads = PulseDownloads()
    @Published var autoDownloadLiked = UserDefaults.standard.bool(forKey: "pulse_auto_download_liked") {
        didSet {
            UserDefaults.standard.set(autoDownloadLiked, forKey: "pulse_auto_download_liked")
            if autoDownloadLiked { downloadLikedTracks() }
        }
    }
    private func downloadLikedTracks() {
        downloads.downloadAll(PulseLibrary.ordered(state.liked, in: tracks))
    }
    private func preloadQueue(after id: String) {
        let ids = player.queueIDs
        guard let index = ids.firstIndex(of: id) else { return }
        // Keep only the next few files warm. Explicit playlist downloads remain persistent.
        let upcoming = (0..<min(5,ids.count)).compactMap { trackIndex[ids[(index + $0) % ids.count]] }
        downloads.preload(upcoming, after: id)
    }
    let devices = PulseDevices()
    #if os(iOS)
    private lazy var watchBridge = PulseWatchBridge(store: self)
    #endif
    private var remoteClock: Task<Void, Never>?
    private var remoteActive = false
    private var applyingDevice = false
    private var syncingDeviceSettings = false
    private var transferError: String?

    private var equalizerSubscription: AnyCancellable?
    private var favoriteSubscription: AnyCancellable?
    private var downloadSubscription: AnyCancellable?
    @Published var repeatOne = false {
        didSet { player.command(["action": "repeatOne", "enabled": repeatOne]) }
    }
    @Published var shuffle = UserDefaults.standard.bool(forKey: "pulse_shuffle") {
        didSet { if syncingDeviceSettings { return }; UserDefaults.standard.set(shuffle, forKey: "pulse_shuffle"); if !applyingDevice && devices.controlsRemote { devices.control("shuffle", enabled: shuffle) } else { player.command(["action": "shuffle", "enabled": shuffle]) } }
    }
    @Published var dj = UserDefaults.standard.object(forKey: "pulse_dj_native") as? Bool ?? true {
        didSet { if syncingDeviceSettings { return }; UserDefaults.standard.set(dj, forKey: "pulse_dj_native"); if !applyingDevice && devices.controlsRemote { devices.control("dj", enabled: dj) } else { player.command(["action": "dj", "enabled": dj]) } }
    }
    @Published var volume = min(1, max(0, UserDefaults.standard.object(forKey: "pulse_native_volume") as? Double ?? 0.8)) {
        didSet { if syncingDeviceSettings { return }; UserDefaults.standard.set(volume, forKey: "pulse_native_volume"); if !applyingDevice && devices.controlsRemote { devices.control("volume", value: volume) } else { player.command(["action": "volume", "value": volume]) } }
    }
    private var token = ""
    private let loadSession: () async -> String
    private var keychainCleanup: Task<Void, Never>?
    private var generation = UUID()
    private var publicTracks: [PulseTrack] = []
    private var ownedTracks: [PulseTrack] = []
    private var mutation: Task<Void, Never>?
    private var mutating = false
    private var stateRevision = 0
    private var started = false
    private struct TrackPreviewSession {
        let id: UUID, generation: UUID
        let track: String, owner: String
        let resume: Bool
        let interrupt: () -> Void
    }
    private var trackPreviewSession: TrackPreviewSession?
    func beginTrackPreview(interrupt: @escaping () -> Void) -> UUID {
        interruptTrackPreview()
        let id = UUID(), local = !devices.controlsRemote && !remoteActive
        trackPreviewSession = TrackPreviewSession(id: id, generation: generation, track: currentID, owner: user?.id ?? "", resume: local && !paused && !currentID.isEmpty, interrupt: interrupt)
        if local { player.command(["action": "pause"]) }
        return id
    }
    func endTrackPreview(_ id: UUID, resume: Bool) {
        guard let session = trackPreviewSession, session.id == id else { return }
        trackPreviewSession = nil
        guard resume, session.resume, session.generation == generation, session.track == currentID, session.owner == (user?.id ?? ""), !devices.controlsRemote, !remoteActive, paused else { return }
        player.command(["action": "resume"])
    }
    private func interruptTrackPreview() {
        guard let session = trackPreviewSession else { return }
        trackPreviewSession = nil; session.interrupt()
    }
    private let player = NativePlayer()
    var currentTrack: PulseTrack? { trackIndex[currentID] }
    var signedIn: Bool { user != nil }
    func adjacentTrack(_ direction: Int) -> PulseTrack? {
        guard let id = player.adjacentID(direction) else { return nil }
        return trackIndex[id]
    }

    init(loadSession: @escaping () async -> String = {
        await Task.detached(priority: .userInitiated) { PulseKeychain.load() }.value
    }) {
        self.loadSession = loadSession
        tracks = downloads.offlineTracks
        downloadSubscription = downloads.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        devices.snapshot = { [weak self] in self?.deviceSnapshot() ?? PulseDeviceSnapshot(state: PulseDeviceState(), queue: [], originalQueue: []) }
        devices.applyCommand = { [weak self] command, now in guard let self else { throw CancellationError() }; try await self.applyDevice(command, now: now) }
        devices.onFocus = { [weak self] focus in self?.deviceFocus(focus) }
        devices.onActionError = { [weak self] message in self?.error = message }
        player.onSystemCommand = { [weak self] action, position in
            guard let self else { return false }
            self.interruptTrackPreview()
            if self.devices.controlsRemote { self.devices.control(action, position: position); return true }
            if ["resume", "next", "previous"].contains(action) { self.devices.claimLocal() }
            return false
        }
        player.onState = { [weak self] value in self?.receivePlayback(value) }
        player.onBeat = { [weak self] value in
            guard let self else { return }
            self.beat.receive(value)
            #if os(iOS)
            if self.musicFeedback && !self.devices.controlsRemote { self.musicMotor.receive(value) }
            #endif
        }
        player.onFavorite = { [weak self] id in
            guard let self, let track = self.tracks.first(where: { $0.id == id }), self.signedIn else { return }
            self.like(track)
        }
        player.command(["action": "volume", "value": volume])
        player.command(["action": "shuffle", "enabled": shuffle])
        equalizerSubscription = equalizer.$config.sink { [weak self] value in self?.player.setEqualizer(value) }
        favoriteSubscription = Publishers.CombineLatest3($currentID, $user, $state).sink { [weak self] id, user, state in
            self?.player.setFavoriteState(trackID: id, available: user != nil, liked: state.liked.contains(id))
        }
    }
    // NativePlayer delivers callbacks on the main queue. This boundary is also
    // exercised by the regression test for library invalidations.
    func receivePlayback(_ value: [String: Any]) {
        if value["historySaved"] as? Bool == true { Task { await self.refresh() }; return }
        if let message = value["error"] as? String { transferError = message; error = message; return }
        if remoteActive && !applyingDevice { return }
        playback.receive(value)
        let id = value["id"] as? String ?? ""
        let nextPaused = value["paused"] as? Bool ?? true
        if currentID != id { currentID = id; preloadQueue(after: id) }
        if paused != nextPaused { paused = nextPaused }
    }
    func start() async {
        #if os(iOS)
        watchBridge.start()
        #endif
        if !started { started = true; await restore() }
    }
    // Initial restoration must complete independently of the perpetual sync loop.
    func pollUpdates() async {
        while !Task.isCancelled {
            do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
            await refresh()
        }
    }
    func restore() async {
        let readStamp = generation
        let restoredToken = await loadSession()
        guard generation == readStamp, !Task.isCancelled else { return }
        token = restoredToken
        if !restoredToken.isEmpty { generation = UUID() }
        let stamp = generation
        if !token.isEmpty {
            do {
                let identity: PulseIdentity = try await PulseAPI.request("api/auth/me", token: token)
                guard generation == stamp else { return }
                if identity.authenticated { user = identity.user }
                else { clearSession() }
            } catch { if generation == stamp && !Task.isCancelled && downloads.offlineTracks.isEmpty { self.error = "Не удалось восстановить вход: \(error.localizedDescription)" } }
        }
        guard generation == stamp, !Task.isCancelled else { return }
        configureSocial()
        await refresh()
    }
    func signIn(email: String, password: String, name: String, register: Bool, challengeId: String? = nil, code: String = "") async -> Bool {
        guard !authenticating else { return false }
        authenticating = true
        defer { authenticating = false }
        do {
            let route = challengeId == nil ? (register ? "api/auth/register" : "api/auth/login") : "api/auth/code/verify"
            let credentials = challengeId.map { ["challengeId": $0, "code": code] } ?? ["email": email.trimmingCharacters(in: .whitespacesAndNewlines), "password": password, "name": name]
            let session: PulseSession = try await PulseAPI.request(route, method: "POST", body: PulseAPI.json(credentials))
            await keychainCleanup?.value
            try await Task.detached(priority: .userInitiated) { try PulseKeychain.save(session.token) }.value
            clearSession(deleteKeychain: false)
            token = session.token; user = session.user
            configureSocial()
            error = nil
            await refresh()
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
    func logout() async {
        guard !uploading else { error = "Дождись окончания загрузки"; return }
        let oldToken = token
        clearSession()
        // Clear locally first, including on a failed network request.
        let _: PulseOK? = try? await PulseAPI.request("api/auth/logout", token: oldToken, method: "POST")
        await refresh()
    }
    private func clearSession(deleteKeychain: Bool = true) {
        #if os(iOS)
        LivePlaylists.stop()
        #endif
        interruptTrackPreview()
        devices.configure(token: "", owner: ""); remoteClock?.cancel(); remoteActive = false
        djLibrary.clear(); ai.configure(owner: "guest")
        downloads.stopPreloading()
        generation = UUID(); mutation?.cancel(); mutation = nil
        player.command(["action": "stop"])
        token = ""; user = nil; social.configure(token: "", userID: ""); ownedTracks = []; ownedIDs = []; state = PulseLibraryState()
        tracks = PulseLibrary.merge(publicTracks: publicTracks, ownedTracks: [], offlineTracks: downloads.offlineTracks); lastSync = nil
        if deleteKeychain {
            let previous = keychainCleanup
            keychainCleanup = Task.detached(priority: .userInitiated) { await previous?.value; PulseKeychain.clear() }
        }
    }
    func refresh() async {
        guard !syncing, !mutating else { return }
        syncing = true
        let stamp = generation, sessionToken = token, revision = stateRevision
        defer {
            syncing = false
            if stamp != generation { Task { await self.refresh() } }
        }
        do {
            let catalog: PulseCatalog = try await PulseAPI.request("api/catalog")
            guard stamp == generation else { return }
            publicTracks = catalog.tracks
            if !sessionToken.isEmpty {
                async let music: PulseCatalog = PulseAPI.request("api/music", token: sessionToken)
                async let saved: PulseLibraryState = PulseAPI.request("api/state", token: sessionToken)
                let (library, remoteState) = try await (music, saved)
                guard stamp == generation else { return }
                ownedTracks = library.tracks
                let freshIDs = Set(library.tracks.map(\.id))
                if ownedIDs != freshIDs { ownedIDs = freshIDs }
                if revision == stateRevision && state != remoteState { state = remoteState }
                // Retry identity after a transient restore failure without discarding the token.
                if user == nil {
                    let identity: PulseIdentity = try await PulseAPI.request("api/auth/me", token: sessionToken)
                    guard stamp == generation else { return }
                    user = identity.user
                }
            }
            let publicSnapshot = publicTracks, ownedSnapshot = ownedTracks, offlineSnapshot = downloads.offlineTracks
            let merged = await Task.detached(priority: .utility) {
                PulseLibrary.merge(publicTracks: publicSnapshot, ownedTracks: ownedSnapshot, offlineTracks: offlineSnapshot)
            }.value
            guard stamp == generation else { return }
            let libraryChanged = tracks != merged
            if libraryChanged { tracks = merged }
            if autoDownloadLiked { downloadLikedTracks() }
            lastSync = Date()
            configureSocial()
            Task { await self.social.refresh() }
            if !currentID.isEmpty {
                if currentTrack == nil { player.command(["action": "stop"]) }
                else if libraryChanged {
                    let queued = Set(player.queueIDs)
                    let updates = tracks.filter { queued.contains($0.id) }.map(\.nativeValue)
                    player.command(["action": "update", "token": token, "tracks": updates])
                }
            }
        } catch {
            guard stamp == generation else { return }
            if let api = error as? PulseAPIError, api.status == 401 {
                clearSession(); self.error = "Сессия закончилась. Войди снова."
            } else {
                tracks = PulseLibrary.merge(publicTracks: publicTracks, ownedTracks: ownedTracks, offlineTracks: downloads.offlineTracks)
                if tracks.isEmpty { self.error = "Медиатека не обновлена: \(error.localizedDescription)" }
            }
        }
    }
    private func configureSocial() { devices.configure(token: user == nil ? "" : token, owner: user?.id ?? ""); ai.configure(owner: user?.id ?? "guest"); social.configure(token: token, userID: user?.id ?? ""); djLibrary.configure(owner: user?.id ?? "guest") }
    func playWave() {
        let liked = Set(state.liked)
        let seeds = UserDefaults.standard.stringArray(forKey: "pulse_seed_artists_" + (user?.id ?? "")) ?? []
        let artists = Set(Set(tracks.filter { liked.contains($0.id) }.flatMap(PulseArtistCatalog.members)).union(seeds).map(PulseSearch.key))
        let recent = Set(state.history.prefix(20).map(\.id))
        let shuffled = tracks.shuffled()
        let familiar = shuffled.filter { PulseArtistCatalog.members($0).contains { artists.contains(PulseSearch.key($0)) } && !recent.contains($0.id) }
        let discovery = shuffled.filter { !PulseArtistCatalog.members($0).contains { artists.contains(PulseSearch.key($0)) } && !recent.contains($0.id) }
        var queue: [PulseTrack] = []
        for i in 0..<max(familiar.count, discovery.count) {
            if familiar.indices.contains(i) { queue.append(familiar[i]) }
            if discovery.indices.contains(i) { queue.append(discovery[i]) }
        }
        queue += shuffled.filter { recent.contains($0.id) }
        if let first = queue.first { play(first, within: queue) }
    }
    /// Rebuild the whole listening queue so a shake changes the vibe, not just one song.
    @Published private(set) var shakeTime = Date.distantPast
    func shakeVibe() {
        guard tracks.count > 1 else { return }
        shakeTime = Date()
        #if os(iOS)
        PulseShakeFeedback.shared.play()
        #endif
        // Prefer a locally playable opener, then sample a fresh mix across the catalog.
        let current = currentID
        let available = (downloads.cachedTracks + downloads.tracks).compactMap { trackIndex[$0.id] }.filter { $0.id != current }
        let source = downloads.isOffline ? available : tracks
        let stamp = shakeTime
        Task {
            let queue = await Task.detached(priority: .userInitiated) {
                PulseQueueOrder.shake(source, cached: available, current: current) { $0.id }
            }.value
            guard stamp == shakeTime, currentID == current, let first = queue.first, trackIndex[first.id] != nil else { return }
            play(first, within: queue)
        }
    }
    func setPlaylistCover(_ id: String, url: URL) async {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try await Task.detached(priority: .userInitiated) { try PulseCoverCodec.encode(url) }.value
            mutate(["type": "playlistCover", "id": id, "cover": "data:image/jpeg;base64," + data.base64EncodedString()])
        } catch { self.error = error.localizedDescription }
    }
    func play(_ track: PulseTrack, within queue: [PulseTrack]) {
        interruptTrackPreview()
        remoteActive = false; remoteClock?.cancel(); devices.claimLocal()
        applyLocalTransportSettings()
        player.setDJTransitions([:])
        player.command(["action": "play", "id": track.id, "tracks": queue.map(\.nativeValue), "token": token, "dj": dj])
        preloadQueue(after: track.id)
    }
    func playDJ(_ track: PulseTrack, within queue: [PulseTrack], transitions: [String: PulseDJMix]) {
        interruptTrackPreview()
        remoteActive = false; remoteClock?.cancel(); devices.claimLocal()
        applyLocalTransportSettings()
        dj = true; player.setDJTransitions(transitions)
        player.command(["action": "play", "id": track.id, "tracks": queue.map(\.nativeValue), "token": token, "dj": true])
        preloadQueue(after: track.id)
    }
    func togglePlayback() {
        interruptTrackPreview()
        if devices.controlsRemote { devices.control(paused ? "resume" : "pause"); return }
        if paused { devices.claimLocal() }
        player.command(["action": paused ? "resume" : "pause"])
    }
    func next(_ direction: Int) { interruptTrackPreview(); PulseHaptics.fire(.track); if devices.controlsRemote { devices.control(direction > 0 ? "next" : "previous"); return }; devices.claimLocal(); player.command(["action": direction > 0 ? "next" : "previous"]) }
    func seek(_ seconds: Double) { interruptTrackPreview(); if devices.controlsRemote { devices.control("seek", position: seconds); return }; player.command(["action": "seek", "time": seconds]) }
    private func applyLocalTransportSettings() {
        player.command(["action": "shuffle", "enabled": shuffle])
        player.command(["action": "volume", "value": volume])
        player.command(["action": "dj", "enabled": dj])
    }
    private func deviceSnapshot() -> PulseDeviceSnapshot {
        PulseDeviceSnapshot(state: PulseDeviceState(trackId: remoteActive ? "" : currentID, position: remoteActive ? 0 : playback.interpolatedTime, duration: playback.duration, paused: remoteActive || paused, buffering: playback.buffering, shuffle: shuffle, dj: dj, volume: volume), queue: player.queueIDs, originalQueue: player.originalQueueIDs)
    }
    private func deviceFocus(_ focus: PulseDeviceFocus) {
        let remote = focus.online && focus.deviceId != nil && focus.deviceId != devices.id
        guard !applyingDevice else { return }
        if remote != remoteActive { interruptTrackPreview() }
        if remote && !remoteActive { remoteActive = true; player.command(["action": "pause"]) }
        if !remote {
            let wasRemote = remoteActive
            remoteActive = false; remoteClock?.cancel(); remoteClock = nil
            if wasRemote { applyLocalTransportSettings(); player.command(["action": "state"]) }
            return
        }
        if let state = focus.state {
            syncingDeviceSettings = true
            if shuffle != state.shuffle { shuffle = state.shuffle }
            if dj != state.dj { dj = state.dj }
            if volume != state.volume { volume = state.volume }
            syncingDeviceSettings = false
        }
        func update() {
            guard let state = devices.estimatedRemoteState else { return }
            playback.receive(["id": state.trackId, "time": state.position, "duration": state.duration, "paused": state.paused, "buffering": state.buffering])
            if currentID != state.trackId { currentID = state.trackId }
            if paused != state.paused { paused = state.paused }
        }
        update()
        if remoteClock == nil {
            remoteClock = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self, self.remoteActive else { return }
                    if let state = self.devices.estimatedRemoteState { self.playback.receive(["time": state.position, "duration": state.duration]) }
                    do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
                }
            }
        }
    }
    private func applyDevice(_ command: PulseDeviceCommand, now: Double) async throws {
        interruptTrackPreview()
        applyingDevice = true
        defer { applyingDevice = false }
        if command.type == "transfer", var state = command.payload.state {
            await refresh()
            let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
            guard let track = byID[state.trackId] else { throw PulseAPIError(status: 404, message: "Трек недоступен на этом устройстве") }
            var queue = (command.payload.queue ?? []).compactMap { byID[$0] }
            if !queue.contains(where: { $0.id == track.id }) { queue.insert(track, at: 0) }
            let original = (command.payload.originalQueue ?? []).compactMap { byID[$0] }
            if !state.paused && !state.buffering { state.position += max(0, min(30, (now - command.createdAt) / 1000)) }
            remoteActive = false; remoteClock?.cancel(); remoteClock = nil; transferError = nil
            shuffle = state.shuffle; dj = state.dj; volume = state.volume
            player.command(["action": "play", "id": track.id, "tracks": queue.map(\.nativeValue), "originalTracks": original.map(\.nativeValue), "preserveOrder": true, "shuffle": state.shuffle, "token": token, "dj": state.dj, "time": state.position, "paused": state.paused])
            for _ in 0..<100 {
                try Task.checkCancellation()
                if let transferError { throw PulseAPIError(status: 409, message: transferError) }
                if player.readyForTransfer && (state.paused || !playback.buffering) && abs(playback.time - state.position) < 5 { return }
                try await Task.sleep(nanoseconds: 200_000_000)
            }
            player.command(["action": "pause"])
            throw PulseAPIError(status: 408, message: "Не удалось подготовить трек. Попробуй ещё раз")
        } else if let action = command.payload.command {
            switch action {
            case "seek": player.command(["action": "seek", "time": command.payload.position ?? 0])
            case "shuffle": shuffle = command.payload.enabled ?? false
            case "dj": dj = command.payload.enabled ?? false
            case "volume": volume = command.payload.value ?? volume
            case "resume", "pause", "next", "previous": player.command(["action": action])
            default: throw PulseAPIError(status: 400, message: "Неизвестная команда")
            }
        }
    }
    func like(_ track: PulseTrack) { mutate(["type": "like", "id": track.id, "value": !state.liked.contains(track.id)]) }
    func createPlaylist(_ name: String) { mutate(["type": "playlist", "id": UUID().uuidString, "name": name]) }
    func createPlaylist(_ name: String, tracks: [String]) { mutate(["type": "playlist", "id": UUID().uuidString, "name": name, "tracks": tracks]) }
    func add(_ track: PulseTrack, to playlist: PulsePlaylist) { mutate(["type": "add", "id": track.id, "playlist": playlist.id]) }
    func createPlaylistWithCover(_ name: String, cover: String?) async throws -> String {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 100 else { throw PulseAPIError(status: 400, message: "Название: 1–100 символов") }
        let id = UUID().uuidString
        var operation: [String: Any] = ["type": "playlist", "id": id, "name": title]
        if let cover { operation["cover"] = cover }
        let saved = try await enqueueMutation(operation).value
        guard saved.playlists.contains(where: { $0.id == id }) else { throw PulseAPIError(status: 409, message: "Не удалось создать плейлист. Попробуй ещё раз.") }
        return id
    }
    func addTrack(_ track: PulseTrack, toPlaylistID id: String) async throws {
        guard let playlist = state.playlists.first(where: { $0.id == id }) else { throw PulseAPIError(status: 404, message: "Плейлист больше недоступен") }
        guard !playlist.tracks.contains(track.id) else { return }
        _ = try await enqueueMutation(["type": "add", "id": track.id, "playlist": id]).value
    }
    func renamePlaylist(_ id: String, name: String) async throws {
        guard state.playlists.contains(where: { $0.id == id }) else { throw PulseAPIError(status: 404, message: "Плейлист больше недоступен") }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 100 else { throw PulseAPIError(status: 400, message: "Название: 1–100 символов") }
        _ = try await enqueueMutation(["type": "playlistRename", "id": id, "name": title]).value
    }
    func removeTrack(_ trackID: String, fromPlaylistID id: String) async throws {
        guard let playlist = state.playlists.first(where: { $0.id == id }) else { throw PulseAPIError(status: 404, message: "Плейлист больше недоступен") }
        guard playlist.tracks.contains(trackID) else { return }
        _ = try await enqueueMutation(["type": "playlistRemoveTrack", "id": id, "track": trackID]).value
    }
    func moveTrack(_ trackID: String, inPlaylistID id: String, before anchorID: String?) async throws {
        guard let playlist = state.playlists.first(where: { $0.id == id }) else { throw PulseAPIError(status: 404, message: "Плейлист больше недоступен") }
        guard playlist.tracks.contains(trackID), anchorID != trackID else { return }
        var operation: [String: Any] = ["type": "playlistMoveTrack", "id": id, "track": trackID]
        operation["before"] = anchorID.map { $0 as Any } ?? NSNull()
        _ = try await enqueueMutation(operation).value
    }
    private func mutate(_ operation: [String: Any]) {
        guard signedIn else { error = "Войди в аккаунт, чтобы сохранить музыку"; return }
        let request = enqueueMutation(operation), stamp = generation
        Task { [weak self] in
            do { _ = try await request.value }
            catch is CancellationError { }
            catch { if let self, self.generation == stamp { self.error = error.localizedDescription } }
        }
    }
    private func enqueueMutation(_ operation: [String: Any]) -> Task<PulseLibraryState, Error> {
        stateRevision += 1
        let previous = mutation, stamp = generation, sessionToken = token
        let request = Task<PulseLibraryState, Error> { [weak self] in
            await previous?.value
            try Task.checkCancellation()
            guard let self, self.generation == stamp else { throw CancellationError() }
            guard self.signedIn else { throw PulseAPIError(status: 401, message: "Войди в аккаунт, чтобы сохранить музыку") }
            self.mutating = true
            defer { self.mutating = false }
            let saved: PulseLibraryState = try await PulseAPI.request("api/state", token: sessionToken, method: "POST", body: PulseAPI.json(["op": operation]))
            try Task.checkCancellation()
            guard self.generation == stamp else { throw CancellationError() }
            self.stateRevision += 1
            self.state = saved
            if operation["type"] as? String == "like", operation["value"] as? Bool == true, self.autoDownloadLiked,
               let id = operation["id"] as? String, let track = self.tracks.first(where: { $0.id == id }) {
                self.downloads.downloadAll([track])
            }
            return saved
        }
        mutation = Task {
            await withTaskCancellationHandler {
                _ = try? await request.value
            } onCancel: {
                request.cancel()
            }
        }
        return request
    }
    func saveAIPlaylist(_ draft: PulseAIDraft) async -> Bool {
        guard signedIn else { error = "Войди в аккаунт, чтобы сохранить плейлист"; return false }
        let available = Set(tracks.map(\.id)), ids = draft.tracks.filter { available.contains($0) }
        guard !ids.isEmpty else { error = "Треки этой подборки больше недоступны"; return false }
        mutate(["type": "playlist", "id": draft.id, "name": String(draft.name.prefix(80)), "tracks": ids])
        await mutation?.value
        return state.playlists.contains { $0.id == draft.id }
    }
    func importFiles(_ urls: [URL]) async {
        guard signedIn, !uploading else { error = "Войди в аккаунт перед импортом"; return }
        uploading = true
        defer { uploading = false }
        let sessionToken = token, stamp = generation
        var added = 0, duplicates = 0, failed: [String] = []
        let types = ["mp3": "audio/mpeg", "m4a": "audio/mp4", "aac": "audio/aac", "wav": "audio/wav", "flac": "audio/flac", "ogg": "audio/ogg", "opus": "audio/ogg"]
        for (index, url) in urls.enumerated() {
            guard generation == stamp else { return }
            uploadStatus = "\(index + 1) / \(urls.count) · \(url.lastPathComponent)"
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                guard let type = types[url.pathExtension.lowercased()] else { throw PulseAPIError(status: 415, message: "Неподдерживаемый формат") }
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard values.isRegularFile == true, let size = values.fileSize, size > 0, size <= 50 * 1024 * 1024 else { throw PulseAPIError(status: 413, message: "Размер файла должен быть от 1 байта до 50 МБ") }
                let (data, id) = try await Task.detached(priority: .userInitiated) {
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    let id = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    return (data, id)
                }.value
                let metadata = await Self.metadata(url)
                let name = url.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "track"
                let encodedMetadata = String(data: try PulseAPI.json(metadata), encoding: .utf8)!.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
                let result: PulseUpload = try await PulseAPI.request("api/music/\(id)", token: sessionToken, method: "POST", body: data, headers: ["Content-Type": type, "X-File-Name": name, "X-Track-Metadata": encodedMetadata])
                if result.duplicate == true { duplicates += 1 } else { added += 1 }
            } catch { failed.append("\(url.lastPathComponent): \(error.localizedDescription)") }
        }
        uploadStatus = "Загружено: \(added) · Уже есть: \(duplicates) · Ошибок: \(failed.count)"
        if !failed.isEmpty { error = failed.joined(separator: "\n") }
        await refresh()
    }
    private static func metadata(_ url: URL) async -> [String: Any] {
        let asset = AVURLAsset(url: url)
        let metadata = (try? await asset.load(.commonMetadata)) ?? []
        var tags: [String: Any] = [:]
        for item in metadata {
            guard let key = item.commonKey?.rawValue, ["title", "artist", "albumName"].contains(key), let value = try? await item.load(.stringValue) else { continue }
            tags[key == "albumName" ? "album" : key] = value
        }
        if tags["title"] == nil {
            let parts = url.deletingPathExtension().lastPathComponent.components(separatedBy: " - ")
            tags["title"] = parts.count > 1 ? parts.dropFirst().joined(separator: " - ") : parts[0]
            if tags["artist"] == nil { tags["artist"] = parts.count > 1 ? parts[0] : "Моя коллекция" }
        }
        return tags
    }
}
