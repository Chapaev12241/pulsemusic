import AVFoundation
import MediaPlayer
#if os(iOS)
import UIKit
import MediaAccessibility
#else
import AppKit
#endif
import ImageIO

// The audio clock, queue, system controls and listening history run natively.
final class NativePlayer {
    struct Track {
        let id: String, title: String, artist: String, album: String
        let isrc: String?
        let artwork: URL?
        let animatedArtwork: String?
        let url: URL
        init?(_ value: [String: Any]) {
            guard let id = value["id"] as? String, let audio = value["audio"] as? String,
                  let url = URL(string: audio), url.scheme == "https",
                  url.host == "pulse-vibe-music.desyatnichenkoiosyf2.chatgpt.site" else { return nil }
            isrc = value["isrc"] as? String
            self.id = id; self.url = url
            title = value["title"] as? String ?? ""; artist = value["artist"] as? String ?? ""
            album = value["album"] as? String ?? ""
            let imageURL = URL(string: value["artwork"] as? String ?? "")
            artwork = imageURL?.scheme == "https" ? imageURL : nil
            animatedArtwork = value["animatedArtwork"] as? String
        }
    }
    var onSystemCommand: ((String, Double?) -> Bool)?
    var onState: (([String: Any]) -> Void)?
    var onBeat: ((Double) -> Void)?
    var onFavorite: ((String) -> Void)?
    private var favoriteID = ""
    private var favoriteAvailable = false
    private var djTransitions: [String: PulseDJMix] = [:]
    private var currentMix = PulseDJMix(effect: .blend, duration: 3)
    func setDJTransitions(_ values: [String: PulseDJMix]) { djTransitions = values }
    private var queue: [Track] = []
    private var originalQueue: [Track] = []
    private var shuffleEnabled = false
    private var index = 0
    private var player = AVPlayer()
    private var outgoing: AVPlayer?
    private var prepared: AVPlayer?
    private var preparedID: String?
    private var preparedObservation: NSKeyValueObservation?
    private var durationTask: Task<Void, Never>?
    private var assetDuration = 0.0
    private let equalizer = PulseEQController()
    private var observation: NSKeyValueObservation?
    private var itemObservation: NSKeyValueObservation?
    private var clock: Any?
    private var repeatOne = false
    private var restartUntil: TimeInterval = 0
    private var pauseRamp: Timer?
    private var fade: Timer?
    private var meterTimer: Timer?
    private var notifications: [NSObjectProtocol] = []
    private var remoteTargets: [(MPRemoteCommand, Any)] = []
    private var dj = true, wantsPlayback = false, fading = false
    private var gain: Float = 0.8
    private var bearer = ""
    private var listened: Double = 0, lastTime: Double = 0
    private var recorded = false
    #if os(iOS)
    private var recordingCode: String?
    private var codeTask: Task<Void, Never>?
    private var codeCache = [String:String]()
    var onMusicStatus: ((String) -> Void)?
    private var musicObserver: NSCopying?
    private var hapticAvailable: Bool?
    private var hapticPlaying = false
    private var identifying = false

    @available(iOS 18.0, *)
    private func reportMusicStatus() {
        let message: String
        if !MAMusicHapticsManager.shared.isActive {
            message = "Выключено в iOS. Открой Настройки → Универсальный доступ → Музыкальные тактильные сигналы."
        } else if player.currentItem == nil {
            message = "Включи трек на iPhone"
        } else if hapticPlaying && wantsPlayback {
            message = "iOS воспроизводит тактильную дорожку"
        } else if recordingCode == nil {
            message = identifying ? "Ищем код записи…" : "Не удалось определить ISRC трека"
        } else if let available = hapticAvailable {
            message = available ? "Дорожка доступна, ожидаем воспроизведения iOS" : "Для этой записи iOS не нашла тактильную дорожку"
        } else {
            message = "Проверяем дорожку у Apple…"
        }
        onMusicStatus?(message)
    }

    private func identifyRecording() {
        codeTask?.cancel()
        recordingCode = nil
        hapticAvailable = nil
        hapticPlaying = false
        identifying = false
        guard #available(iOS 18.0, *), queue.indices.contains(index), let item = player.currentItem else { return }
        let song = queue[index]
        recordingCode = RecordingLookup.valid(song.isrc) ?? codeCache[song.id]
        identifying = recordingCode == nil
        reportMusicStatus()
        // Publish the identifier even when the system feature is paused.
        // Otherwise Control Center may have no recording to activate.
        codeTask = Task { @MainActor [weak self] in
            var code = self?.recordingCode
            if code == nil {
                let tags = try? await item.asset.loadMetadata(for: .id3Metadata)
                if let tag = tags?.first(where: { $0.identifier == .id3MetadataInternationalStandardRecordingCode }) {
                    code = RecordingLookup.valid(try? await tag.load(.stringValue))
                }
            }
            if code == nil && !Task.isCancelled {
                for _ in 0..<20 {
                    if (self?.duration ?? 0) > 0 { break }
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    if Task.isCancelled { return }
                }
                if let seconds = self?.duration, seconds > 0 {
                    code = await RecordingLookup.find(song, seconds: seconds)
                }
            }
            guard !Task.isCancelled, let self, self.player.currentItem === item else { return }
            self.identifying = false
            guard let code else { self.reportMusicStatus(); return }
            self.codeCache[song.id] = code
            self.recordingCode = code
            self.emit()
            self.reportMusicStatus()
            let available = await MAMusicHapticsManager.shared.isHapticTrackAvailable(forMediaMatching: code)
            guard !Task.isCancelled, self.player.currentItem === item else { return }
            self.hapticAvailable = available
            self.reportMusicStatus()
        }
    }
    #endif
    private var generation = 0
    private var historyTask: URLSessionDataTask?
    #if os(iOS)
    private let session = AVAudioSession.sharedInstance()
    #endif
    private var artworkTask: Task<Void, Never>?
    private var artworkKey: String?
    private var artworkRevision = 0
    private var lastNowPlayingSignature = ""
    private var artworkImage: MPMediaItemArtwork?
    #if os(iOS)
    private var animatedSystemArtwork: Any?
    #endif

    init() {
        let commands = MPRemoteCommandCenter.shared()
        bind(commands.playCommand) { [weak self] in if self?.onSystemCommand?("resume", nil) != true { self?.resume() } }
        bind(commands.pauseCommand) { [weak self] in if self?.onSystemCommand?("pause", nil) != true { self?.pause(smooth: true) } }
        bind(commands.nextTrackCommand) { [weak self] in if self?.onSystemCommand?("next", nil) != true { self?.next(1) } }
        bind(commands.previousTrackCommand) { [weak self] in if self?.onSystemCommand?("previous", nil) != true { self?.next(-1) } }
        for command in [commands.likeCommand, commands.bookmarkCommand] {
            command.isEnabled = false
            remoteTargets.append((command, command.addTarget { [weak self] _ in
                DispatchQueue.main.async { _ = self?.toggleFavoriteFromSystem() }
                return .success
            }))
        }
        let seek = commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            DispatchQueue.main.async { if self?.onSystemCommand?("seek", event.positionTime) != true { self?.seek(event.positionTime) } }; return .success
        }
        remoteTargets.append((commands.changePlaybackPositionCommand, seek))
        let center = NotificationCenter.default
        #if os(iOS)
        if #available(iOS 18.0, *) {
            musicObserver = MAMusicHapticsManager.shared.addStatusObserver { [weak self] code, playing in
                DispatchQueue.main.async {
                    guard let self, self.recordingCode == code else { return }
                    self.hapticPlaying = playing
                    self.reportMusicStatus()
                }
            }
            notifications.append(center.addObserver(forName: MAMusicHapticsManager.activeStatusDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.lastNowPlayingSignature = ""
                if self.recordingCode == nil && !self.identifying { self.identifyRecording() }
                self.reportMusicStatus()
                self.emit()
            })
        }
        notifications.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] notification in
            guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  type == AVAudioSession.InterruptionType.began.rawValue else { return }
            self?.pause() // A call or Siri must never be overridden by an automatic resume.
        })
        notifications.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] notification in
            if notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.pause() }
        })
        #endif
        notifications.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] notification in
            guard let self = self, let item = notification.object as? AVPlayerItem, item === self.player.currentItem else { return }
            guard self.wantsPlayback else { return }
            if self.repeatOne { self.start(self.index, crossfade: false) }
            else { self.next(1) }
        })
        #if os(iOS)
        notifications.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.emit(); if self?.wantsPlayback == true { self?.startMeter() } })
        notifications.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.meterTimer?.invalidate(); self?.onBeat?(0) })
        #else
        notifications.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.emit(); if self?.wantsPlayback == true { self?.startMeter() } })
        notifications.append(center.addObserver(forName: NSApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.meterTimer?.invalidate(); self?.onBeat?(0) })
        #endif
    }
    deinit {
        #if os(iOS)
        codeTask?.cancel()
        if #available(iOS 18.0, *), let musicObserver {
            MAMusicHapticsManager.shared.removeStatusObserver(musicObserver)
        }
        #endif
        fade?.invalidate(); meterTimer?.invalidate(); artworkTask?.cancel(); durationTask?.cancel()
        if let clock = clock { player.removeTimeObserver(clock) }
        notifications.forEach { NotificationCenter.default.removeObserver($0) }
        remoteTargets.forEach { $0.0.removeTarget($0.1) }
    }
    private func bind(_ command: MPRemoteCommand, action: @escaping () -> Void) {
        remoteTargets.append((command, command.addTarget { _ in DispatchQueue.main.async { action() }; return .success }))
    }
    func adjacentID(_ direction: Int) -> String? {
        guard !queue.isEmpty else { return nil }
        return queue[(index + direction + queue.count) % queue.count].id
    }
    func setFavoriteState(trackID: String, available: Bool, liked: Bool) {
        favoriteID = trackID; favoriteAvailable = available && !trackID.isEmpty
        for command in [MPRemoteCommandCenter.shared().likeCommand, MPRemoteCommandCenter.shared().bookmarkCommand] {
            command.isEnabled = favoriteAvailable; command.isActive = liked
            command.localizedTitle = liked ? "Убрать из избранного" : "В избранное"
            command.localizedShortTitle = liked ? "В избранном" : "В избранное"
        }
    }
    @discardableResult func toggleFavoriteFromSystem() -> MPRemoteCommandHandlerStatus {
        guard favoriteAvailable, !favoriteID.isEmpty, let onFavorite else { return .noSuchContent }
        onFavorite(favoriteID); return .success
    }
    private func startMeter() {
        meterTimer?.invalidate()
        #if os(iOS)
        guard UIApplication.shared.applicationState == .active else { return }
        #else
        guard NSApplication.shared.isActive else { return }
        #endif
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.onBeat?(self.wantsPlayback && self.player.timeControlStatus == .playing ? self.equalizer.bassLevel : 0)
        }
    }
    func setEqualizer(_ config: PulseEQConfiguration) {
        equalizer.configure(config)
        equalizer.onError = { [weak self] message in self?.emit(error: message) }
        equalizer.attach(to: player.currentItem); equalizer.attach(to: outgoing?.currentItem)
    }
    var queueIDs: [String] { queue.map(\.id) }
    var originalQueueIDs: [String] { originalQueue.map(\.id) }
    var readyForTransfer: Bool { player.currentItem?.status == .readyToPlay }
    func command(_ body: [String: Any]) {
        switch body["action"] as? String {
        case "play":
            let incoming = (body["tracks"] as? [[String: Any]] ?? []).compactMap(Track.init)
            guard let id = body["id"] as? String else { return }
            let preserving = body["preserveOrder"] as? Bool == true
            let items = shuffleEnabled && !preserving ? PulseQueueOrder.shuffled(incoming, keeping: id, key: { $0.id }) : incoming
            guard let target = items.firstIndex(where: { $0.id == id }) else { return }
            originalQueue = (body["originalTracks"] as? [[String: Any]])?.compactMap(Track.init) ?? incoming
            if let enabled = body["shuffle"] as? Bool { shuffleEnabled = enabled }
            bearer = body["token"] as? String ?? ""
            dj = body["dj"] as? Bool ?? true
            if !preserving, queue.indices.contains(index), queue[index].id == id, player.currentItem != nil, player.currentItem?.status != .failed {
                queue = items; index = target; resume()
            } else { queue = items; start(target, crossfade: false, at: body["time"] as? Double ?? 0, shouldPlay: !(body["paused"] as? Bool ?? false)) }
        case "update":
            bearer = body["token"] as? String ?? ""
            let fresh = Dictionary(uniqueKeysWithValues: (body["tracks"] as? [[String: Any]] ?? []).compactMap(Track.init).map { ($0.id, $0) })
            let currentID = queue.indices.contains(index) ? queue[index].id : ""
            originalQueue = originalQueue.compactMap { fresh[$0.id] }
            queue = queue.compactMap { fresh[$0.id] }
            if let target = queue.firstIndex(where: { $0.id == currentID }) { index = target }
            else if !currentID.isEmpty { command(["action": "stop"]) }
        case "resume":
            guard queue.indices.contains(index) else { return }
            if player.currentItem?.status == .failed { start(index, crossfade: false) } else { resume() }
        case "repeatOne": repeatOne = body["enabled"] as? Bool ?? false
        case "pause": pause(smooth: true)
        case "next": next(1)
        case "previous": next(-1)
        case "seek": if let time = body["time"] as? Double { seek(time) }
        case "volume": gain = min(1, max(0, (body["value"] as? NSNumber)?.floatValue ?? 0.8)); if !fading && pauseRamp == nil { player.volume = gain }
        case "shuffle":
            shuffleEnabled = body["enabled"] as? Bool ?? false
            let current = queue.indices.contains(index) ? queue[index].id : ""
            preparedObservation = nil; prepared?.pause(); prepared = nil; preparedID = nil
            queue = shuffleEnabled ? PulseQueueOrder.shuffled(originalQueue, keeping: current, key: { $0.id }) : originalQueue
            index = queue.firstIndex(where: { $0.id == current }) ?? 0
            emit()
        case "dj": dj = body["enabled"] as? Bool ?? false; if !dj { finishFade() }
        case "stop": pause(); preparedObservation = nil; prepared?.pause(); prepared = nil; preparedID = nil; generation += 1; historyTask?.cancel(); bearer = ""; queue = []; originalQueue = []; player.replaceCurrentItem(with: nil); emit()
        case "state": emit()
        default: break
        }
    }
    private func activate() throws {
        #if os(iOS)
        try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try session.setActive(true)
        #endif
    }
    private func resume() {
        if pauseRamp != nil { finishFade() }
        guard player.currentItem != nil else { return }
        do { try activate(); wantsPlayback = true; player.play(); startMeter(); emit() }
        catch { emit(error: "Не удалось включить системный звук") }
    }
    private func pause(smooth: Bool = false) {
        // Interruptions and headphone removal still stop immediately.
        wantsPlayback = false
        meterTimer?.invalidate(); onBeat?(0)
        guard smooth, player.rate > 0 else { player.pause(); finishFade(); emit(); return }
        fade?.invalidate(); fade = nil
        pauseRamp?.invalidate()
        let start = ProcessInfo.processInfo.systemUptime
        let a = player.volume, b = outgoing?.volume ?? 0
        pauseRamp = Timer.scheduledTimer(withTimeInterval: 0.012, repeats: true) { [weak self] timer in
            guard let self, self.pauseRamp === timer else { timer.invalidate(); return }
            let remaining = max(0, 1 - Float((ProcessInfo.processInfo.systemUptime - start) / 0.22))
            self.player.volume = a * remaining
            self.outgoing?.volume = b * remaining
            if remaining == 0 { self.finishFade(); self.emit() }
        }
        emit()
    }
    private func seek(_ seconds: Double) {
        guard seconds.isFinite else { return }
        finishFade()
        let target = max(0, min(seconds, duration > 0 ? duration : seconds))
        lastTime = target
        lastNowPlayingSignature = ""
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] done in
            if done { DispatchQueue.main.async { self?.lastNowPlayingSignature = ""; self?.emit() } }
        }
    }
    private var duration: Double {
        let value = player.currentItem?.duration.seconds ?? 0
        return value.isFinite && value > 0 ? value : assetDuration
    }
    private func next(_ direction: Int) {
        guard !queue.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // A second press may arrive before the first AVPlayer seek completes.
        if direction < 0 && now >= restartUntil && player.currentTime().seconds >= 5 {
            restartUntil = now + 0.65
            seek(0); emit(); return
        }
        start((index + direction + queue.count) % queue.count, crossfade: direction > 0 && dj && wantsPlayback)
    }
    private func makePlayer(_ url: URL) -> AVPlayer {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        return AVPlayer(playerItem: AVPlayerItem(asset: asset))
    }
    private func start(_ target: Int, crossfade: Bool, at position: Double = 0, shouldPlay: Bool = true) {
        guard queue.indices.contains(target) else { return }
        do { try activate() } catch { emit(error: "Не удалось включить системный звук"); return }
        restartUntil = 0
        finishFade(); observation = nil; itemObservation = nil
        currentMix = djTransitions[queue[target].id] ?? PulseDJMix(effect: .blend, duration: 3)
        if let clock = clock { player.removeTimeObserver(clock); self.clock = nil }
        if crossfade { outgoing = player } else { player.pause() }
        let targetTrack = queue[target]
        if let cached = PulseDownloads.localURL(targetTrack.id) {
            prepared?.pause()
            player = makePlayer(cached)
        } else {
            player = preparedID == targetTrack.id ? (prepared ?? makePlayer(targetTrack.url)) : makePlayer(targetTrack.url)
        }
        preparedObservation = nil; prepared = nil; preparedID = nil
        equalizer.attach(to: player.currentItem)
        player.automaticallyWaitsToMinimizeStalling = true
        player.currentItem?.preferredForwardBufferDuration = 15
        index = target; listened = 0; lastTime = 0; recorded = false
        #if os(iOS)
        identifyRecording()
        #endif
        durationTask?.cancel(); assetDuration = 0
        if let item = player.currentItem {
            durationTask = Task { @MainActor [weak self] in
                guard let length = try? await item.asset.load(.duration), !Task.isCancelled, let self, self.player.currentItem === item else { return }
                if length.seconds.isFinite && length.seconds > 0 { self.assetDuration = length.seconds; self.emit() }
            }
        }
        wantsPlayback = shouldPlay; fading = crossfade; player.volume = crossfade ? 0 : gain
        itemObservation = player.currentItem?.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            DispatchQueue.main.async {
                self?.pause()
                self?.emit(error: "Трек недоступен. Обнови библиотеку и попробуй ещё раз")
            }
        }
        clock = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] _ in self?.tick() }
        observation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if self.player.timeControlStatus == .playing && self.fading && self.fade == nil { self.beginFade() }
                if self.player.currentItem?.status == .failed { self.finishFade(); self.emit(error: "Трек недоступен. Обнови библиотеку и попробуй ещё раз") }
                self.emit()
            }
        }
        let incoming = player
        if position > 0 {
            lastTime = position
            incoming.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak incoming] finished in
                DispatchQueue.main.async {
                    guard let self, let incoming, self.player === incoming, finished else { return }
                    if self.wantsPlayback { incoming.play(); self.startMeter() }; self.emit()
                }
            }
        } else if shouldPlay { player.play(); startMeter() }
        emit()
    }
    private func beginFade() {
        var last = ProcessInfo.processInfo.systemUptime
        var elapsed = 0.0
        fade = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let now = ProcessInfo.processInfo.systemUptime, delta = min(0.1, max(0, now - last)); last = now
            // Keep the old track audible if the incoming stream has to buffer again.
            guard self.player.timeControlStatus == .playing else { self.outgoing?.volume = self.gain; return }
            elapsed += delta
            let fraction = min(1, elapsed / self.currentMix.duration)
            self.player.volume = self.gain * Float(sin(fraction * .pi / 2))
            self.outgoing?.volume = self.gain * Float(cos(fraction * .pi / 2))
            self.equalizer.transition(item: self.player.currentItem, value: PulseDJFXParameters.values(effect: self.currentMix.effect, progress: fraction, incoming: true))
            self.equalizer.transition(item: self.outgoing?.currentItem, value: PulseDJFXParameters.values(effect: self.currentMix.effect, progress: fraction, incoming: false))
            if fraction >= 1 { self.finishFade() }
        }
    }
    private func finishFade() {
        if let ramp = pauseRamp { ramp.invalidate(); pauseRamp = nil; player.pause() }
        fade?.invalidate(); fade = nil; outgoing?.pause(); outgoing = nil
        fading = false; player.volume = gain
        equalizer.resetTransition()
    }
    private func tick() {
        let time = player.currentTime().seconds
        if time.isFinite {
            let delta = time - lastTime
            if player.timeControlStatus == .playing && delta > 0 && delta < 1 { listened += delta }
            lastTime = time
            if !recorded && duration > 0 && listened >= min(30, duration / 2) { saveHistory() }
            let nextID = adjacentID(1) ?? ""
            let transitionDuration = djTransitions[nextID]?.duration ?? 3
            if wantsPlayback && queue.count > 1, preparedID != nextID, let upcoming = queue.first(where: { $0.id == nextID }) {
                preparedObservation = nil; prepared?.pause()
                let candidate = makePlayer(PulseDownloads.localURL(upcoming.id) ?? upcoming.url)
                prepared = candidate; preparedID = nextID
                candidate.currentItem?.preferredForwardBufferDuration = 10
                preparedObservation = candidate.observe(\.status, options: [.initial, .new]) { [weak self] candidate, _ in
                    guard candidate.status == .readyToPlay else { return }
                    DispatchQueue.main.async {
                        guard let self, self.prepared === candidate, candidate.status == .readyToPlay else { return }
                        self.preparedObservation = nil
                        candidate.preroll(atRate: 1) { _ in }
                    }
                }
            }
            if wantsPlayback && !repeatOne && dj && !fading && duration > 5 && duration - time <= transitionDuration + 0.8 && duration - time > 0 && queue.count > 1 { next(1); return }
        }
        emit()
    }
    private func saveHistory() {
        guard !bearer.isEmpty, queue.indices.contains(index) else { return }
        recorded = true
        let trackID = queue[index].id, sessionGeneration = generation
        var request = URLRequest(url: URL(string: "https://pulse-vibe-music.desyatnichenkoiosyf2.chatgpt.site/api/state")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["op": ["type": "history", "id": trackID]])
        historyTask = URLSession.shared.dataTask(with: request) { [weak self] _, response, error in
            DispatchQueue.main.async {
                guard let self = self, self.generation == sessionGeneration else { return }
                if error != nil || (response as? HTTPURLResponse)?.statusCode != 200 {
                    self.emit(error: "История не синхронизирована — проверь сеть")
                } else { self.onState?(["historySaved": true]) }
            }
        }
        historyTask?.resume()
    }
    private func loadArtwork(_ track: Track?) {
        let key = track.map { $0.id + "|" + ($0.artwork?.absoluteString ?? "") + "|" + ($0.animatedArtwork ?? "") }
        guard artworkKey != key else { return }
        artworkTask?.cancel(); artworkKey = key; artworkImage = nil; artworkRevision += 1
        #if os(iOS)
        animatedSystemArtwork = nil
        #endif
        guard let track else { return }
        if let url = Bundle.main.url(forResource: "now-playing-fallback", withExtension: "png"),
           let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 512] as CFDictionary) {
            artworkImage = Self.systemArtwork(image)
        }
        let value = PulseTrack(id: track.id, title: track.title, artist: track.artist, album: track.album, genres: nil, artwork: track.artwork?.absoluteString, audio: track.url.absoluteString)
        artworkTask = Task { @MainActor [weak self] in
            let image = await PulseArtworkCache.shared.image(for: value)
            guard let self, !Task.isCancelled, self.artworkKey == key else { return }
            if let image { self.artworkImage = Self.systemArtwork(image); self.artworkRevision += 1; self.emit() }
            #if os(iOS)
            if #available(iOS 26.0, *), let remote = track.animatedArtwork.flatMap(URL.init(string:)),
               let file = await PulseMotionCache.shared.file(remote), !Task.isCancelled, self.artworkKey == key {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 720, height: 960)
                if let frame = try? await generator.image(at: .zero).image, !Task.isCancelled, self.artworkKey == key {
                    let preview = UIImage(cgImage: frame)
                    self.animatedSystemArtwork = MPMediaItemAnimatedArtwork(artworkID: remote.absoluteString,
                        previewImageRequestHandler: { _ in preview }, videoAssetFileURLRequestHandler: { _ in file })
                    self.artworkRevision += 1; self.emit()
                }
            }
            #endif
        }
    }
    private static func systemArtwork(_ cg: CGImage) -> MPMediaItemArtwork {
        #if os(iOS)
        let image = UIImage(cgImage: cg)
        #else
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        #endif
        return MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
    private func emit(error: String? = nil) {
        let seconds = player.currentTime().seconds
        let playing = wantsPlayback && player.currentItem != nil
        let track = queue.indices.contains(index) ? queue[index] : nil
        var result: [String: Any] = ["id": track?.id ?? "", "time": seconds.isFinite ? seconds : 0, "duration": duration, "paused": !playing, "buffering": playing && player.timeControlStatus != .playing]
        result["equalizerActive"] = equalizer.hasProcessedAudio && playing && player.rate > 0
        if let error = error { result["error"] = error }
        if let track = track {
            loadArtwork(track)
            var info: [String: Any] = [MPMediaItemPropertyTitle: track.title, MPMediaItemPropertyArtist: track.artist, MPMediaItemPropertyAlbumTitle: track.album, MPMediaItemPropertyPlaybackDuration: duration, MPNowPlayingInfoPropertyElapsedPlaybackTime: seconds.isFinite ? seconds : 0, MPNowPlayingInfoPropertyPlaybackRate: player.rate]
            if let artworkImage = artworkImage { info[MPMediaItemPropertyArtwork] = artworkImage }
            #if os(iOS)
            if #available(iOS 18.0, *), let recordingCode {
                info[MPNowPlayingInfoPropertyInternationalStandardRecordingCode] = recordingCode
            }
            if #available(iOS 26.0, *), let animated = animatedSystemArtwork as? MPMediaItemAnimatedArtwork,
               MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork) {
                info[MPNowPlayingInfoProperty3x4AnimatedArtwork] = animated
            }
            #endif
            info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
            info[MPNowPlayingInfoPropertyIsLiveStream] = false
            info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
            info[MPNowPlayingInfoPropertyExternalContentIdentifier] = track.id
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = index
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = queue.count
            var signature = track.id + "|" + String(player.rate) + "|" + String(artworkRevision)
            #if os(iOS)
            signature += "|" + (recordingCode ?? "")
            if #available(iOS 18.0, *), signature != lastNowPlayingSignature { reportMusicStatus() }
            #endif
            signature += "|" + String(Int(duration)) + "|" + String(index) + "|" + String(queue.count)
            if signature != lastNowPlayingSignature {
                MPNowPlayingInfoCenter.default().nowPlayingInfo = info
                lastNowPlayingSignature = signature
                #if os(macOS)
                MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
                #endif
            }
        } else { loadArtwork(nil); MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; lastNowPlayingSignature = "" }
        onState?(result)
    }
}

#if os(iOS)
// Music Haptics uses recording identifiers, never the artist or album ID.
private enum RecordingLookup {
    struct ResultList: Decodable {
        struct Song: Decodable {
            struct Artist: Decodable { let name: String }
            let artist: Artist
            let title: String
            let duration: Double
            let isrc: String?
        }
        let data: [Song]
    }
    static func valid(_ raw: String?) -> String? {
        guard let code = raw?.uppercased().replacingOccurrences(of: "-", with: ""),
              code.range(of: "^[A-Z]{2}[A-Z0-9]{3}[0-9]{7}$", options: .regularExpression) != nil else { return nil }
        return code
    }
    static func find(_ song: NativePlayer.Track, seconds: Double) async -> String? {
        let artist = PulseArtistCatalog.primary(song.artist)
        var query = URLComponents(string: "https://api.deezer.com/search/track")!
        query.queryItems = [URLQueryItem(name: "q", value: artist + " " + song.title), URLQueryItem(name: "limit", value: "12")]
        guard let url = query.url,
              let (bytes, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 8)),
              (response as? HTTPURLResponse)?.statusCode == 200, bytes.count < 1048576,
              let result = try? JSONDecoder().decode(ResultList.self, from: bytes) else { return nil }
        let codes = Set(result.data.compactMap { row -> String? in
            guard abs(row.duration - seconds) <= 3, PulseSearch.key(row.title) == PulseSearch.key(song.title),
                  PulseSearch.key(row.artist.name) == PulseSearch.key(artist) else { return nil }
            return valid(row.isrc)
        })
        return codes.count == 1 ? codes.first : nil
    }
}
#endif
