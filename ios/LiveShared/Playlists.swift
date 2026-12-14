import ActivityKit
import AppIntents
import Foundation

struct PlaylistAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var id: String
        var name: String
        var count: Int
        var position: String
        var jpeg: Data?
        var message: String?
    }
    let owner: String
}
struct BrowsePulsePlaylist: LiveActivityIntent {
    static var title: LocalizedStringResource = "Листать плейлисты Pulse"
    static var openAppWhenRun = false
    @Parameter(title: "Вперёд") var forward: Bool
    init() {}
    init(_ next: Bool) { forward = next }
    @MainActor func perform() async throws -> some IntentResult {
        #if !PULSE_WIDGET
        await LivePlaylists.act(forward ? 1 : -1)
        #endif
        return .result()
    }
}
struct PlayPulsePlaylist: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Слушать плейлист Pulse"
    static var openAppWhenRun = false
    @Parameter(title: "Плейлист") var playlist: String
    init() {}
    init(_ id: String) { playlist = id }
    @MainActor func perform() async throws -> some IntentResult {
        #if !PULSE_WIDGET
        await LivePlaylists.act(0, expected: playlist)
        #endif
        return .result()
    }
}
