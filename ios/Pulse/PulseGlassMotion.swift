import SwiftUI
#if os(iOS)
import CoreMotion
import UIKit
#endif

@MainActor
protocol PulseMotionSource: AnyObject {
    var available: Bool { get }
    func start(_ receive: @escaping (CGPoint?) -> Void)
    func stop()
}

enum PulseGlassTilt {
    static func normalized(_ point: CGPoint, relativeTo baseline: CGPoint) -> CGPoint {
        guard point.x.isFinite, point.y.isFinite, baseline.x.isFinite, baseline.y.isFinite else { return .zero }
        return CGPoint(x: min(1, max(-1, (point.x - baseline.x) * 2.4)), y: min(1, max(-1, (point.y - baseline.y) * 2.4)))
    }
}

// Shared independently of PulseStore: sensor ticks only invalidate glass rims,
// never the library, playback clock or the content inside each panel.
@MainActor
final class PulseGlassMotion: ObservableObject {
    #if os(iOS)
    static let shared = PulseGlassMotion(source: PulseDeviceMotionSource())
    #else
    static let shared = PulseGlassMotion()
    #endif
    @Published private(set) var tilt = CGPoint.zero
    private(set) var active = false
    private let source: PulseMotionSource?
    private var baseline: CGPoint?
    private var generation = 0
    init(source: PulseMotionSource? = nil) { self.source = source }
    func setEnabled(_ enabled: Bool) {
        let next = enabled && source?.available == true
        guard next != active else { return }
        generation += 1; let stamp = generation
        active = next; baseline = nil
        if next {
            source?.start { [weak self] point in
                guard let self, self.active, self.generation == stamp else { return }
                guard let point else { self.setEnabled(false); return }
                guard point.x.isFinite, point.y.isFinite else { return }
                if self.baseline == nil { self.baseline = point }
                let target = PulseGlassTilt.normalized(point, relativeTo: self.baseline ?? point)
                let value = CGPoint(x: self.tilt.x * 0.65 + target.x * 0.35, y: self.tilt.y * 0.65 + target.y * 0.35)
                // Ignore hand tremor instead of invalidating every visible rim.
                if abs(value.x - self.tilt.x) + abs(value.y - self.tilt.y) > 0.025 { self.tilt = value }
            }
        } else { source?.stop(); if tilt != .zero { tilt = .zero } }
    }
}

#if os(iOS)
@MainActor
private final class PulseDeviceMotionSource: PulseMotionSource {
    private let manager = CMMotionManager()
    var available: Bool { manager.isDeviceMotionAvailable }
    func start(_ receive: @escaping (CGPoint?) -> Void) {
        guard available else { receive(nil); return }
        manager.deviceMotionUpdateInterval = 1.0 / 15
        manager.startDeviceMotionUpdates(to: .main) { motion, error in
            guard error == nil, let motion else { receive(nil); return }
            // Device-frame gravity is fused from the gyro and accelerometer;
            // transient acceleration doesn't throw the highlight across a panel.
            receive(CGPoint(x: motion.gravity.x, y: -motion.gravity.y))
        }
    }
    func stop() { manager.stopDeviceMotionUpdates() }
    deinit { manager.stopDeviceMotionUpdates() }
}
#endif

struct PulseGlassLifecycle: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.pulseReducedMotion) private var reducedMotion
    @Environment(\.accessibilityReduceTransparency) private var reducedTransparency
    @AppStorage("pulse_glass_enabled") private var glass = true
    @AppStorage("pulse_glass_motion") private var motion = true
    private var enabled: Bool { phase == .active && glass && motion && !reducedMotion && !reducedTransparency }
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .task(id: enabled) { PulseGlassMotion.shared.setEnabled(enabled) }
            .onDisappear { PulseGlassMotion.shared.setEnabled(false) }
    }
}

#if os(iOS)
@MainActor
final class PulseShakeDetector: ObservableObject {
    private let manager = CMMotionManager()
    private var lastShake = Date.distantPast
    private var firstImpulse: Date?
    private var armed = true
    var onShake: (() -> Void)?
    func start() {
        guard manager.isAccelerometerAvailable, !manager.isAccelerometerActive else { return }
        manager.accelerometerUpdateInterval = 1.0 / 30.0
        manager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let self, let a = data?.acceleration else { return }
            let magnitude = sqrt(a.x*a.x + a.y*a.y + a.z*a.z)
            // Require two distinct impulses, with a quiet interval between them.
            if magnitude < 1.5 { self.armed = true }
            let now = Date()
            guard self.armed, magnitude > 2.35, now.timeIntervalSince(self.lastShake) > 1.2 else { return }
            self.armed = false
            if let first = self.firstImpulse, now.timeIntervalSince(first) >= 0.18,
               now.timeIntervalSince(first) <= 1.1 {
                self.firstImpulse = nil
                self.lastShake = now
                self.onShake?()
            } else {
                self.firstImpulse = now
            }
        }
    }
    func stop() { manager.stopAccelerometerUpdates(); firstImpulse = nil; armed = true }
    deinit { manager.stopAccelerometerUpdates() }
}
struct PulseShakeModifier: ViewModifier {
    @StateObject private var detector = PulseShakeDetector()
    let action: () -> Void
    @Environment(\.scenePhase) private var phase
    @AppStorage("pulse_shake_enabled") private var enabled = true
    func body(content: Content) -> some View {
        content.task(id: enabled && phase == .active) {
            detector.stop()
            guard enabled && phase == .active else { return }
            detector.onShake = action
            detector.start()
        }.onDisappear { detector.stop() }
    }
}
extension View { func pulseShakeAction(_ action: @escaping () -> Void) -> some View { modifier(PulseShakeModifier(action: action)) } }

private struct PulseShakeTransition: ViewModifier {
    let trigger: Date
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var active = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(active && !reducedMotion ? 0.99 : 1)

            .overlay {
                PulseShakeRipple(active: active, reducedMotion: reducedMotion)
            }
            .task(id: trigger) {
                guard abs(trigger.timeIntervalSinceNow) < 0.4 else { return }
                // Cancellation keeps repeated shakes from leaving the interface transformed.
                withAnimation(.easeOut(duration: 0.11)) { active = true }
                do { try await Task.sleep(for: .milliseconds(290)) }
                catch { active = false; return }
                withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) { active = false }
            }
    }
}

private struct PulseShakeRipple: View {
    let active: Bool
    let reducedMotion: Bool
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Ellipse().fill(RadialGradient(colors: [Color.purple, Color.purple.opacity(0)], center: .center, startRadius: 0, endRadius: geometry.size.width * 0.60))
                    .frame(width: geometry.size.width * 1.5, height: geometry.size.height * 0.6)
                    .offset(x: active ? 80 : -140, y: active ? -160 : 300)
                Ellipse().fill(RadialGradient(colors: [PulseTheme.accent, PulseTheme.accent.opacity(0)], center: .center, startRadius: 0, endRadius: geometry.size.width * 0.60))
                    .frame(width: geometry.size.width * 1.6, height: geometry.size.height * 0.55)
                    .offset(x: active ? -100 : 150, y: active ? 220 : -240)
                Ellipse().fill(RadialGradient(colors: [Color.blue, Color.blue.opacity(0)], center: .center, startRadius: 0, endRadius: geometry.size.width * 0.60))
                    .frame(width: geometry.size.width, height: geometry.size.height * 0.6)
                    .offset(y: active ? 0 : 350)
            }
            
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .ignoresSafeArea()
        .opacity(active ? (reducedMotion ? 0.16 : 0.68) : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    func pulseShakeTransition(trigger: Date) -> some View {
        modifier(PulseShakeTransition(trigger: trigger))
    }
}
#endif
