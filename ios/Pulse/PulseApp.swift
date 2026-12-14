import SwiftUI

@main
struct PulseApp: App {
    #if os(iOS)
    @StateObject private var store = LivePlaylists.store
    #else
    @StateObject private var store = PulseStore()
    #endif
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("pulse_reduce_motion") private var appReducedMotion = false
    init() { PulseTheme.registerFonts() }
    var body: some Scene {
        WindowGroup("Pulse") {
            PulseLaunchView()
                .environmentObject(store)
                #if os(macOS)
                .background(PulseTouchBarHost(store: store).frame(width: 0, height: 0))
                .background(PulseMacWindowChrome().frame(width: 0, height: 0))
                #endif
                .background(PulseGlassLifecycle())
                .environment(\.pulseReducedMotion, systemReducedMotion || appReducedMotion)
                .preferredColorScheme(.dark)
                .tint(PulseTheme.accent)
                .font(PulseTheme.body(15))
                .onChange(of: phase) { _, value in
                    if value == .active { Task { await store.refresh() } }
                }
        }
        #if os(macOS)
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 760)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Обновить медиатеку") { Task { await store.refresh() } }.keyboardShortcut("r")
                Button("Воспроизвести / пауза") { store.togglePlayback() }.keyboardShortcut(.space, modifiers: [])
            }
        }
        #endif
    }
}
