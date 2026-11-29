#if os(iOS)
import WatchConnectivity
import UIKit

/// A local remote control. Credentials and audio URLs never cross this channel.
@MainActor
final class PulseWatchBridge: NSObject, WCSessionDelegate {
    private weak var store: PulseStore?
    private var clock: Task<Void, Never>?
    private var contextSent = Date.distantPast
    private var sentArtworkKey = ""
    private var artworkKey = ""
    private var artwork: Data?
    private var artworkTask: Task<Void, Never>?
    init(store: PulseStore) { self.store = store; super.init() }
    func start() {
        guard WCSession.isSupported(), clock == nil else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                self?.publish()
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
            }
        }
    }
    private func snapshot() -> [String: Any] {
        guard let store else { return [:] }
        let track = store.currentTrack
        let key = (track?.id ?? "") + (track?.artwork ?? "")
        if key != artworkKey {
            artworkKey = key; artwork = nil; artworkTask?.cancel()
            if let track {
                artworkTask = Task { [weak self] in
                    guard let cg = await PulseArtworkCache.shared.image(for: track), !Task.isCancelled else { return }
                    let format = UIGraphicsImageRendererFormat(); format.scale = 1
                    let data = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160), format: format).image { _ in
                        UIImage(cgImage: cg).draw(in: CGRect(x: 0, y: 0, width: 160, height: 160))
                    }.jpegData(compressionQuality: 0.75)
                    guard let self, self.artworkKey == key else { return }
                    self.artwork = data; self.publish()
                }
            }
        }
        var value: [String: Any] = ["id": track?.id ?? "", "title": track?.title ?? "Выбери музыку", "artist": track?.artist ?? "в Pulse на iPhone", "paused": store.paused, "time": store.playback.time, "duration": store.playback.duration, "liked": store.state.liked.contains(store.currentID), "canLike": store.signedIn, "volume": store.volume, "remote": store.devices.controlsRemote, "updated": Date().timeIntervalSince1970]
        if let artwork { value["artwork"] = artwork }
        return value
    }
    private func publish() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        let value = snapshot()
        if Date().timeIntervalSince(contextSent) >= 15 {
            try? session.updateApplicationContext(value); contextSent = Date()
        }
        if session.isReachable {
            var live = value
            let key = artwork == nil ? "" : artworkKey
            if key == sentArtworkKey { live.removeValue(forKey: "artwork") }
            session.sendMessage(live, replyHandler: nil, errorHandler: { _ in })
            sentArtworkKey = key
        }
    }
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) { Task { @MainActor [weak self] in self?.publish() } }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) { Task { @MainActor [weak self] in self?.publish() } }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor [weak self] in
            guard let self, let store = self.store else { replyHandler([:]); return }
            let action = message["action"] as? String ?? "state"
            if action != "state", !store.devices.controlsRemote,
               let id = message["id"] as? String, id == store.currentID, !id.isEmpty {
                switch action {
                case "toggle": store.togglePlayback()
                case "next": store.next(1)
                case "previous": store.next(-1)
                case "like": if store.signedIn, let track = store.currentTrack { store.like(track) }
                case "seek": if let value = message["value"] as? Double, value.isFinite { store.seek(min(max(0, value), store.playback.duration)) }
                case "volume": if let value = message["value"] as? Double, value.isFinite { store.volume = min(1, max(0, value)) }
                default: break
                }
            }
            replyHandler(self.snapshot()); self.publish()
        }
    }
}
#endif
