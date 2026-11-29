import SwiftUI
import WatchKit
import WatchConnectivity

@MainActor
final class WatchPlayer: NSObject, ObservableObject, WCSessionDelegate {
    @Published var value: [String: Any] = [:]
    @Published var reachable = false
    @Published var pending = false
    private var timeout: Task<Void, Never>?
    override init() {
        super.init()
        if WCSession.isSupported() { WCSession.default.delegate = self; WCSession.default.activate() }
    }
    var id: String { value["id"] as? String ?? "" }
    var available: Bool { reachable && value["remote"] as? Bool != true && !id.isEmpty }
    func command(_ action: String, value number: Double? = nil) {
        let session = WCSession.default
        reachable = session.isReachable
        guard reachable, action == "state" || (available && !pending) else { return }
        var request: [String: Any] = ["action": action, "id": id]
        if let number { request["value"] = number }
        if action != "state" { pending = true }
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }; self?.pending = false
        }
        session.sendMessage(request, replyHandler: { [weak self] result in
            Task { @MainActor in self?.value = result; self?.pending = false }
        }, errorHandler: { [weak self] _ in Task { @MainActor in self?.pending = false; self?.reachable = WCSession.default.isReachable } })
    }
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor [weak self] in self?.value = session.receivedApplicationContext; self?.command("state") }
    }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) { Task { @MainActor [weak self] in self?.reachable = session.isReachable; self?.command("state") } }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) { receive(applicationContext) }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { receive(message) }
    nonisolated private func receive(_ message: [String: Any]) { Task { @MainActor [weak self] in if let self {
        var merged = message
        if self.id == message["id"] as? String, merged["artwork"] == nil { merged["artwork"] = self.value["artwork"] }
        self.value = merged
    }; self?.reachable = WCSession.default.isReachable } }
}

@main
struct PulseWatchApp: App {
    @StateObject private var player = WatchPlayer()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            WatchPlayerView(player: player)
                .tint(Color(red: 0.76, green: 0.68, blue: 1))
                .onChange(of: phase) { _, phase in if phase == .active { player.command("state") } }
        }
    }
}

struct WatchPlayerView: View {
    @ObservedObject var player: WatchPlayer
    private var paused: Bool { player.value["paused"] as? Bool ?? true }
    private var duration: Double { max(0, player.value["duration"] as? Double ?? 0) }
    var body: some View {
        TabView {
            ScrollView {
                VStack(spacing: 8) {
                    if let data = player.value["artwork"] as? Data, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFill().frame(width: 92, height: 92).clipShape(RoundedRectangle(cornerRadius: 19))
                    } else {
                        Image(systemName: "waveform").font(.system(size: 34)).frame(width: 92, height: 92).background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 19))
                    }
                    Text(player.value["title"] as? String ?? "Pulse").font(.headline).lineLimit(2).multilineTextAlignment(.center)
                    Text(player.value["artist"] as? String ?? "Музыка с iPhone").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    ProgressView(value: min(duration, max(0, player.value["time"] as? Double ?? 0)), total: max(1, duration))
                    HStack(spacing: 10) {
                        control("backward.fill", "Предыдущий трек", "previous")
                        control(paused ? "play.fill" : "pause.fill", paused ? "Играть" : "Пауза", "toggle", prominent: true)
                        control("forward.fill", "Следующий трек", "next")
                    }
                    if !player.reachable { Text("Открой Pulse на iPhone").font(.caption2).foregroundStyle(.secondary) }
                    else if player.value["remote"] as? Bool == true { Text("Музыка на другом устройстве").font(.caption2).foregroundStyle(.secondary) }
                }.padding(.horizontal, 8)
            }
            ScrollView {
                VStack(spacing: 16) {
                    Text("На iPhone").font(.headline)
                    control(player.value["liked"] as? Bool == true ? "heart.fill" : "heart", "Нравится", "like")
                        .disabled(player.value["canLike"] as? Bool != true)
                    HStack {
                        control("gobackward.10", "Назад на 10 секунд", "seek", number: max(0, (player.value["time"] as? Double ?? 0) - 10))
                        control("goforward.10", "Вперёд на 10 секунд", "seek", number: min(duration, (player.value["time"] as? Double ?? 0) + 10))
                    }
                    Text("Громкость").font(.caption).foregroundStyle(.secondary)
                    Slider(value: Binding(get: { player.value["volume"] as? Double ?? 0.8 }, set: { player.command("volume", value: $0) }), in: 0...1)
                        .disabled(!player.available || player.pending)
                }.padding()
            }
        }.tabViewStyle(.page).background(.black)
    }
    private func control(_ icon: String, _ label: String, _ action: String, prominent: Bool = false, number: Double? = nil) -> some View {
        Button { player.command(action, value: number) } label: {
            Image(systemName: icon).font(.system(size: prominent ? 24 : 17, weight: .semibold)).frame(width: prominent ? 52 : 38, height: prominent ? 52 : 38)
                .background(prominent ? Color.accentColor.opacity(0.25) : Color.white.opacity(0.08), in: Circle())
        }.buttonStyle(.plain).accessibilityLabel(label).disabled(!player.available || player.pending)
    }
}
