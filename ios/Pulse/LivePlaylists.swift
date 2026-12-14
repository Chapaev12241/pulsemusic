#if os(iOS)
import SwiftUI
import ActivityKit

@MainActor enum LivePlaylists {
    static let store = PulseStore()
    typealias Panel = Activity<PlaylistAttributes>
    static var active: Panel? { Panel.activities.first { $0.activityState == .active || $0.activityState == .stale } }
    static var generation = UUID()
    static var cursor: String?
    static func stop() {
        generation = UUID()
        cursor = nil
        for panel in Panel.activities { Task { await panel.end(nil, dismissalPolicy: .immediate) } }
    }
    static func choices() -> [PulsePlaylistItem] {
        PulsePlaylistItem.all(store: store).filter { !$0.tracks.isEmpty }
    }
    static func start() async -> String? {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return "Разреши Live Activities в настройках iPhone для Pulse." }
        guard let item = choices().first else { return "Добавь музыку хотя бы в один плейлист." }
        guard active == nil else { return nil }
        let state = makeState(item, 0, choices().count)
        do {
            let panel = try Panel.request(attributes: PlaylistAttributes(owner: store.user?.id ?? ""), content: ActivityContent(state: state, staleDate: nil), pushType: nil)
            cursor = item.id
            await enrich(panel, item, state, generation)
            return nil
        } catch { return error.localizedDescription }
    }
    static func makeState(_ item: PulsePlaylistItem, _ i: Int, _ total: Int) -> PlaylistAttributes.ContentState {
        .init(id: item.id, name: String(item.name.prefix(48)), count: item.tracks.count, position: "\(i+1) / \(total)")
    }
    static func act(_ direction: Int, expected: String = "") async {
        guard let panel = active else { return }
        await store.start()
        guard panel.attributes.owner == (store.user?.id ?? ""), active?.id == panel.id else { return }
        let items = choices()
        guard !items.isEmpty else { stop(); return }
        let last = cursor ?? panel.content.state.id
        let current = items.firstIndex { $0.id == last } ?? 0
        let i = (current + direction + items.count) % items.count
        let item = items[i]
        generation = UUID()
        let stamp = generation
        cursor = item.id
        var state = makeState(item, i, items.count)
        if direction == 0, expected == item.id, let first = item.tracks.first {
            store.play(first, within: item.tracks)
            state.message = String(first.title.prefix(40))
        }
        if panel.content.state.id == item.id { state.jpeg = panel.content.state.jpeg }
        await panel.update(ActivityContent(state: state, staleDate: nil))
        if state.jpeg == nil { await enrich(panel, item, state, stamp) }
    }
    static func enrich(_ panel: Panel, _ item: PulsePlaylistItem, _ value: PlaylistAttributes.ContentState, _ stamp: UUID) async {
        var image = PulsePlaylistCoverImages.image(item.cover, size: 52)
        if image == nil, let first = item.tracks.first { image = await PulseArtworkCache.shared.image(for: first) }
        guard let image, generation == stamp, active?.id == panel.id else { return }
        // Keep the entire ActivityKit payload below 4 KB without App Group entitlements.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        for side in [96,72,48,32] {
            let size = CGSize(width: CGFloat(side), height: CGFloat(side))
            let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.53) { _ in
                UIImage(cgImage: image).draw(in: CGRect(origin: .zero,size: size))
            }
            var state = value
            state.jpeg = data
            if let bytes = try? JSONEncoder().encode(state), bytes.count < 3300 {
                await panel.update(ActivityContent(state: state, staleDate: nil))
                break
            }
        }
    }
}
struct LivePlaylistSettings: View {
    @State private var active = false
    @State private var message: String?
    @Environment(\.scenePhase) private var phase
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Плейлисты Live", systemImage: "waveform.circle.fill").font(.headline)
            Text("На экране блокировки и в Dynamic Island будут видны названия и обложки. Удерживай островок, чтобы открыть управление.").font(.footnote).foregroundStyle(PulseTheme.muted)
            Button(active ? "Убрать панель" : "Показать панель") {
                if active { LivePlaylists.stop(); active = false; message = nil }
                else { Task { message = await LivePlaylists.start(); active = LivePlaylists.active != nil } }
            }.buttonStyle(.borderedProminent)
            if let message { Text(message).font(.footnote) }
        }.padding(20).pulseGlass()
        .onAppear { active = LivePlaylists.active != nil }
        .onChange(of: phase) { _, p in if p == .active { active = LivePlaylists.active != nil } }
    }
}
#endif
