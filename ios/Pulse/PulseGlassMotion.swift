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
    @Environment(\.pulseReducedMotion) private var reduced
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @State private var progress: CGFloat = 1

    func body(content: Content) -> some View {
        content.overlay {
            PulseSurge(progress: progress, quiet: reduced || systemReduced)
                .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        }
        .onChange(of: trigger) { _, _ in
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) { progress = 0 }
            withAnimation(.linear(duration: 0.53)) { progress = 1 }
        }
    }
}

// One scalar drives the moving crest and its softer, trailing ribbons.
private struct PulseSurge: View, Animatable {
    var progress: CGFloat
    let quiet: Bool
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    var body: some View {
        Canvas { context, size in
            let t = min(1, max(0, progress))
            guard t < 1, size.width > 0, size.height > 0 else { return }
            let w = size.width, h = size.height
            let fade = Double(min(1, t * 9, (1 - t) * 4))
            if quiet {
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(PulseTheme.accent.opacity(0.13 * fade)))
                return
            }
            let y = h * (1.14 - 1.53 * t)
            let colors: [Color] = [.purple, .indigo, .cyan, PulseTheme.accent, .pink, .purple]
            context.blendMode = .screen
            for i in 0..<4 {
                let k = CGFloat(i)
                let base = y + h * k * 0.046
                let phase = t * 5 + k * 0.8
                let amplitude = h * (0.10 + k * 0.016)
                var path = Path()
                path.move(to: CGPoint(x: -w * 0.15, y: base + amplitude * sin(phase)))
                path.addCurve(to: CGPoint(x: w * 1.15, y: base - amplitude * cos(phase)),
                              control1: CGPoint(x: w * 0.28, y: base - amplitude * 2.1),
                              control2: CGPoint(x: w * 0.71, y: base + amplitude * sin(phase + 1)))
                let start = w * (0.20 - t * 0.65 + k * 0.07)
                let paint = GraphicsContext.Shading.linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: start, y: base), endPoint: CGPoint(x: start + w * 1.42, y: base))
                var layer = context
                layer.opacity = fade * [0.42, 0.52, 0.34, 0.22][i]
                layer.addFilter(.blur(radius: [12, 24, 34, 42][i]))
                layer.stroke(path, with: paint, lineWidth: h * (0.055 + k * 0.048))
                if i == 0 {
                    context.opacity = fade * 0.78
                    context.stroke(path, with: paint, lineWidth: 3)
                }
            }
        }
    }
}

extension View {
    func pulseShakeTransition(trigger: Date) -> some View {
        modifier(PulseShakeTransition(trigger: trigger))
    }
}
#endif
