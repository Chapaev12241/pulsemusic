import SwiftUI
#if os(iOS)
import UIKit
#endif

enum PulseFeedbackKind: Sendable { case tap, transport, track, favorite, shuffle, navigation, seekEnd }
struct PulseScrubFeedbackGate {
    private(set) var active = false
    private var position = 0.0
    private var lastPulse = -Double.infinity
    mutating func begin(at value: Double) { active = true; position = value; lastPulse = -.infinity }
    mutating func end() { active = false }
    mutating func moved(to value: Double, now: Double) -> Bool {
        guard active, value.isFinite, now.isFinite, abs(value - position) >= 0.04, now - lastPulse >= 0.06 else { return false }
        position = value; lastPulse = now; return true
    }
}
enum PulseHaptics {
    static func fire(_ kind: PulseFeedbackKind) {
        #if os(iOS)
        Task { @MainActor in PulseHapticDriver.shared.fire(kind) }
        #endif
    }
    static func beginScrub(at value: Double) {
        #if os(iOS)
        Task { @MainActor in PulseHapticDriver.shared.begin(at: value) }
        #endif
    }
    static func scrub(to value: Double) {
        #if os(iOS)
        Task { @MainActor in PulseHapticDriver.shared.scrub(to: value) }
        #endif
    }
    static func endScrub(completed: Bool = true) {
        #if os(iOS)
        Task { @MainActor in PulseHapticDriver.shared.end(completed: completed) }
        #endif
    }
}
#if os(iOS)
@MainActor
private final class PulseHapticDriver {
    static let shared = PulseHapticDriver()
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let soft = UIImpactFeedbackGenerator(style: .soft)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private let selection = UISelectionFeedbackGenerator()
    private var gate = PulseScrubFeedbackGate()
    private var lastFeedback = -Double.infinity
    private var enabled: Bool { UIApplication.shared.applicationState == .active && UserDefaults.standard.object(forKey: "pulse_haptics") as? Bool != false }
    func fire(_ kind: PulseFeedbackKind) {
        guard enabled else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastFeedback >= 0.04 else { return }; lastFeedback = now
        switch kind {
        case .tap: light.impactOccurred(intensity: 0.24); light.prepare()
        case .transport: rigid.impactOccurred(intensity: 0.38); rigid.prepare()
        case .track: medium.impactOccurred(intensity: 0.60); medium.prepare()
        case .favorite: soft.impactOccurred(intensity: 0.50); soft.prepare()
        case .shuffle, .navigation: selection.selectionChanged(); selection.prepare()
        case .seekEnd: soft.impactOccurred(intensity: 0.12); soft.prepare()
        }
    }
    func begin(at value: Double) { gate.begin(at: value); if enabled { soft.prepare() } }
    func scrub(to value: Double) {
        guard enabled, gate.moved(to: value, now: ProcessInfo.processInfo.systemUptime) else { return }
        soft.impactOccurred(intensity: 0.08); soft.prepare()
    }
    func end(completed: Bool) { let wasActive = gate.active; gate.end(); if completed && wasActive { fire(.seekEnd) } }
}
#endif

struct PulseTactileButton: PrimitiveButtonStyle {
    var feedback: PulseFeedbackKind? = .tap
    func makeBody(configuration: Configuration) -> some View {
        Button { if let feedback { PulseHaptics.fire(feedback) }; configuration.trigger() } label: { configuration.label }.buttonStyle(PulsePressVisual())
    }
}
struct PulsePrimaryButton: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { PulseHaptics.fire(.transport); configuration.trigger() } label: { configuration.label }.buttonStyle(PulsePrimaryVisual())
    }
}
struct PulseIconButton: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { PulseHaptics.fire(.tap); configuration.trigger() } label: { configuration.label }.buttonStyle(PulseIconVisual())
    }
}

#if os(iOS)
import CoreHaptics

@MainActor
final class PulseShakeFeedback {
    static let shared = PulseShakeFeedback()
    private var engine: CHHapticEngine?
    private var player: CHHapticPatternPlayer?

    func play() {
        guard UIApplication.shared.applicationState == .active,
              UserDefaults.standard.object(forKey: "pulse_haptics") as? Bool != false else { return }
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            PulseHaptics.fire(.track); return
        }
        do {
            let motor = try engine ?? CHHapticEngine()
            if engine == nil {
                motor.playsHapticsOnly = true
                motor.isAutoShutdownEnabled = true
                engine = motor
            }
            // Rise with the wave, brighten at the crest, then dissolve softly.
            func curve(_ id: CHHapticDynamicParameter.ID, _ points: [(Double, Float)]) -> CHHapticParameterCurve {
                CHHapticParameterCurve(parameterID: id, controlPoints: points.map {
                    CHHapticParameterCurve.ControlPoint(relativeTime: $0.0, value: $0.1)
                }, relativeTime: 0)
            }
            let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.88),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.36)
            ], relativeTime: 0, duration: 0.51)
            let pattern = try CHHapticPattern(events: [event], parameterCurves: [
                curve(.hapticIntensityControl, [(0,0.12),(0.10,0.48),(0.22,1),(0.29,0.79),(0.4,0.27),(0.51,0)]),
                curve(.hapticSharpnessControl, [(0,-0.28),(0.22,0.34),(0.34,0.02),(0.51,-0.35)])
            ])
            let started = Date()
            motor.start { [weak self] error in
                Task { @MainActor in
                    guard let self, UIApplication.shared.applicationState == .active,
                          Date().timeIntervalSince(started) < 0.15 else { return }
                    do {
                        if let error { throw error }
                        self.player = try motor.makePlayer(with: pattern)
                        try self.player?.start(atTime: CHHapticTimeImmediate)
                    } catch {
                        self.engine = nil
                        PulseHaptics.fire(.track)
                    }
                }
            }
        } catch { PulseHaptics.fire(.track) }
    }
}
#endif

#if os(iOS)
// Reuse the player's PCM envelope. Only rising bass transients trigger the motor.
@MainActor
final class PulseMusicFeedback {
    private let motor = UIImpactFeedbackGenerator(style: .soft)
    private var average = 0.0, previous = 0.0, last = -Double.infinity

    func receive(_ level: Double) {
        defer { average += (level - average) * 0.18; previous = level }
        guard level > 0.14, level > average * 1.24, level - previous > 0.09 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - last >= 0.19, UIApplication.shared.applicationState == .active,
              UserDefaults.standard.object(forKey: "pulse_haptics") as? Bool != false else { return }
        last = now
        motor.impactOccurred(intensity: CGFloat(min(0.85, 0.18 + (level - average) * 0.8)))
    }
}

struct PulseMusicFeedbackButton: View {
    @ObservedObject var store: PulseStore
    @AppStorage("pulse_haptics") private var haptics = true
    var body: some View {
        Button { store.musicFeedback.toggle() } label: {
            Image(systemName: UIImage(systemName: "apple.haptics.and.music.note") == nil ? "waveform" : "apple.haptics.and.music.note")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(store.musicFeedback && haptics ? Color(red: 0.96, green: 0.73, blue: 0.49) : PulseTheme.muted)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PulseTactileButton(feedback: .tap))
        .disabled(!haptics || store.devices.controlsRemote)
        .accessibilityLabel("Вибрация в такт музыке")
        .accessibilityValue(store.musicFeedback && haptics ? "Включена" : "Выключена")
    }
}
#endif
