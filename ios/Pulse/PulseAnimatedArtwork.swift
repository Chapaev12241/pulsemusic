import SwiftUI
import AVFoundation
import CryptoKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// Only trusted, bounded artwork assets are fetched. The same disk file serves
// the in-app loop and the system's local-file-only animated artwork API.
actor PulseMotionCache {
    static let shared = PulseMotionCache()
    private var clearing = false
    private var pending: [URL: Task<URL?, Never>] = [:]
    private let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("PulseMotion", isDirectory: true)
    func clear() async {
        guard !clearing else { return }
        clearing = true
        defer { clearing = false }
        // Drain downloads before removing files so late completions cannot refill the cache.
        let tasks = Array(pending.values)
        tasks.forEach { $0.cancel() }
        for task in tasks { _ = await task.value }
        pending.removeAll()
        try? FileManager.default.removeItem(at: folder)
    }
    func file(_ remote: URL) async -> URL? {
        guard !clearing else { return nil }
        guard remote.scheme == "https", remote.host == "pulse-vibe-music.desyatnichenkoiosyf2.chatgpt.site" else { return nil }
        let name = SHA256.hash(data: Data(remote.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        let local = folder.appendingPathComponent(name + ".mp4")
        if FileManager.default.fileExists(atPath: local.path) {
            let asset = AVURLAsset(url: local)
            if let duration = try? await asset.load(.duration), duration.seconds > 0,
               let video = try? await asset.loadTracks(withMediaType: .video), !video.isEmpty { return local }
            try? FileManager.default.removeItem(at: local)
        }
        if let task = pending[remote] { return await task.value }
        let folder = folder
        let task = Task<URL?, Never> {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var request = URLRequest(url: remote); request.timeoutInterval = 60
                let (temporary, response) = try await URLSession.shared.download(for: request)
                defer { try? FileManager.default.removeItem(at: temporary) }
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      response.url?.host == remote.host,
                      response.mimeType == "video/mp4",
                      let size = try FileManager.default.attributesOfItem(atPath: temporary.path)[.size] as? NSNumber,
                      size.intValue > 0, size.intValue <= 8 * 1024 * 1024 else { return nil }
                // URLSession names downloads *.tmp. AVFoundation can reject
                // otherwise valid MP4 bytes at that URL ("Cannot Open"). Give
                // the local asset its real media extension before inspection.
                let staged = folder.appendingPathComponent(UUID().uuidString + ".partial.mp4")
                try FileManager.default.moveItem(at: temporary, to: staged)
                defer { try? FileManager.default.removeItem(at: staged) }
                let asset = AVURLAsset(url: staged)
                let duration = try await asset.load(.duration).seconds
                guard duration.isFinite, duration > 0, duration <= 15,
                      !(try await asset.loadTracks(withMediaType: .video)).isEmpty else { return nil }
                // Keep the cache bounded. Recent/current system artwork files are
                // retained for at least a day so Now Playing handlers stay valid.
                let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
                for file in files {
                    let values = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                    if let date = values?.contentModificationDate, date < Date().addingTimeInterval(-86400) { try? FileManager.default.removeItem(at: file) }
                }
                let cached = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                let count = cached.filter { !$0.hasSuffix(".partial.mp4") }.count
                if count >= 24 {
                    // A full cache must evict old media instead of rejecting every new video.
                    let oldest = files.filter { !$0.lastPathComponent.hasSuffix(".partial.mp4") }.sorted {
                        ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) <
                        ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
                    }
                    for file in oldest.prefix(count - 23) { try? FileManager.default.removeItem(at: file) }
                }
                try FileManager.default.moveItem(at: staged, to: local)
                return local
            } catch { return nil }
        }
        pending[remote] = task
        let result = await task.value
        pending[remote] = nil
        return result
    }
}

@MainActor
final class PulseMotionPlayback: ObservableObject {
    @Published private(set) var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var loadedPath: String?
    func load(_ remote: URL?) async {
        // Metadata refreshes and foreground transitions must not tear down the same video.
        if let remote, loadedPath == remote.path, player != nil { return }
        stop()
        guard let remote, let file = await PulseMotionCache.shared.file(remote), !Task.isCancelled else { return }
        let player = AVQueuePlayer(); player.isMuted = true
        player.actionAtItemEnd = .none
        player.automaticallyWaitsToMinimizeStalling = false
        player.preventsDisplaySleepDuringVideoPlayback = false
        #if os(iOS)
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        #endif
        let asset = AVURLAsset(url: file)
        guard let video = try? await asset.loadTracks(withMediaType: .video).first,
              let range = try? await video.load(.timeRange), !Task.isCancelled else { return }
        // Loop only the video sample range, excluding a possible empty MP4 tail.
        let duration = CMTimeSubtract(range.duration, CMTime(seconds: 1.0 / 24, preferredTimescale: 600))
        guard duration.seconds > 0 else { return }
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: asset), timeRange: CMTimeRange(start: range.start, duration: duration))
        loadedPath = remote.path
        self.player = player
    }
    func setPlaying(_ value: Bool) { if value { player?.play() } else { player?.pause() } }
    func stop() { player?.pause(); looper?.disableLooping(); player?.removeAllItems(); player = nil; looper = nil; loadedPath = nil }
}

struct PulseMotionBackground: View {
    let track: PulseTrack?
    let paused: Bool
    @Binding var ready: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var motion = PulseMotionPlayback()
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var enabled: Bool { !reduceMotion && !lowPower && phase == .active }
    private var videoURL: URL? {
        guard let track else { return nil }
        // Probe the track endpoint even when a saved metadata snapshot lacks its video URL.
        return URL(string: track.animatedArtwork ?? "https://pulse-vibe-music.desyatnichenkoiosyf2.chatgpt.site/api/animated-artwork/" + track.id)
    }
    var body: some View {
        ZStack {
            PulseAmbientBackground()
            if let player = motion.player, enabled {
                GeometryReader { geometry in
                    PulseMotionSurface(player: player) { displayed in
                        guard motion.player === player else { return }
                        // AVPlayerLooper can report a transient not-ready state while swapping
                        // loop items. Keeping the layer mounted avoids a static-cover flash.
                        if displayed { ready = true }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                }.ignoresSafeArea()
                LinearGradient(colors: [.black.opacity(0.3), .black.opacity(0.45), .black.opacity(0.94)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .task(id: enabled ? track?.id : nil) {
            guard enabled else { motion.setPlaying(false); return }
            if motion.player == nil { ready = false }
            await motion.load(videoURL)
            motion.setPlaying(enabled && !paused)
        }
        .onChange(of: track?.id) { _, _ in ready = false }
        .onChange(of: paused) { _, value in motion.setPlaying(enabled && !value) }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
        .onDisappear { ready = false; motion.stop() }
    }
}

private final class PulseMotionSurfaceObserver {
    private var observation: NSKeyValueObservation?
    var onReady: ((Bool) -> Void)?
    func watch(_ layer: AVPlayerLayer) {
        observation = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            let ready = layer.isReadyForDisplay
            DispatchQueue.main.async { self?.onReady?(ready) }
        }
    }
    func stop() { observation?.invalidate(); observation = nil; onReady = nil }
}

#if os(iOS)
private final class PulseMotionLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
}
private struct PulseMotionSurface: UIViewRepresentable {
    let player: AVQueuePlayer
    let onReady: (Bool) -> Void
    func makeCoordinator() -> PulseMotionSurfaceObserver { PulseMotionSurfaceObserver() }
    func makeUIView(context: Context) -> UIView {
        let view = PulseMotionLayerView()
        if let layer = view.layer as? AVPlayerLayer {
            layer.videoGravity = .resizeAspectFill
            context.coordinator.watch(layer)
        }
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.onReady = onReady
        if let layer = view.layer as? AVPlayerLayer, layer.player !== player { layer.player = player }
    }
    static func dismantleUIView(_ view: UIView, coordinator: PulseMotionSurfaceObserver) { coordinator.stop(); (view.layer as? AVPlayerLayer)?.player = nil }
}
#else
private struct PulseMotionSurface: NSViewRepresentable {
    let player: AVQueuePlayer
    let onReady: (Bool) -> Void
    func makeCoordinator() -> PulseMotionSurfaceObserver { PulseMotionSurfaceObserver() }
    func makeNSView(context: Context) -> NSView {
        let view = NSView(); view.wantsLayer = true
        let layer = AVPlayerLayer(); layer.videoGravity = .resizeAspectFill; view.layer = layer
        context.coordinator.watch(layer)
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { context.coordinator.onReady = onReady; if let layer = view.layer as? AVPlayerLayer, layer.player !== player { layer.player = player } }
    static func dismantleNSView(_ view: NSView, coordinator: PulseMotionSurfaceObserver) { coordinator.stop(); (view.layer as? AVPlayerLayer)?.player = nil }
}
#endif
