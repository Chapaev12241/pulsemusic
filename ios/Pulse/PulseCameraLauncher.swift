#if os(iOS)
import SwiftUI
import AVKit
import AVFoundation

private extension Notification.Name {
    static let pulseCameraToggle = Notification.Name("pulse.camera.toggle")
}

@available(iOS 18.0, *)
struct PulseCameraLauncher: View {
    @AppStorage("pulse_camera_lab") private var enabled = true
    var body: some View {
        if enabled {
            Button { NotificationCenter.default.post(name: .pulseCameraToggle, object: nil) } label: {
                Image(systemName: "camera.fill").frame(width: 40,height: 40).background(PulseTheme.panel,in: Circle())
            }.buttonStyle(.plain).accessibilityLabel("Включить или выключить Camera Control")
        }
    }
}

extension View {
    @ViewBuilder func pulseCameraControl(store: PulseStore, allowed: Bool) -> some View {
        if #available(iOS 18.0, *) { modifier(CameraCarousel(store: store, allowed: allowed)) }
        else { self }
    }
}

@available(iOS 18.0, *)
private struct CameraCarousel: ViewModifier {
    let store: PulseStore
    let allowed: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.pulseReducedMotion) private var reduced
    @AppStorage("pulse_camera_lab") private var enabled = true
    @State private var items: [PulsePlaylistItem] = []
    @State private var index = 0
    @State private var ready = false
    @State private var visible = false
    @State private var timer: Task<Void,Never>?

    private func stop() {
        timer?.cancel()
        ready = false
        visible = false
        items = []
    }
    private func reveal() {
        guard ready, !items.isEmpty else { return }
        timer?.cancel()
        visible = true
        timer = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            visible = false
        }
    }
    private func confirm() {
        guard ready, phase == .active, items.indices.contains(index) else { return }
        guard visible else { reveal(); return }
        let queue = items[index].tracks
        stop()
        if let first = queue.first { PulseHaptics.fire(.track); store.play(first, within: queue) }
    }
    func body(content: Content) -> some View {
        content.background {
            if !items.isEmpty {
                CameraSurface(titles: items.map(\.name), activate: reveal, change: { i in
                    guard items.indices.contains(i) else { return }
                    if i != index { index = i; PulseHaptics.fire(.navigation) }
                    reveal()
                }, confirm: confirm, status: { error in
                    if let error { stop(); store.error = error }
                    else { ready = true }
                })
            }
        }
        .overlay(alignment: .trailing) {
            if !items.isEmpty {
                VStack(alignment: .trailing, spacing: 8) {
                    if visible && items.indices.contains(index) { strip.transition(.move(edge: .trailing).combined(with: .opacity)) }
                    Button(action: stop) {
                        Label(ready ? "Камера вкл.  ×" : "Камера…  ×", systemImage: "camera.fill")
                            .font(.caption.bold()).foregroundStyle(.mint).padding(10).background(.black.opacity(0.86),in: Capsule())
                    }.buttonStyle(.plain).accessibilityLabel("Выключить камеру")
                }.padding(.trailing, 8).offset(y: 44)
                .animation(reduced ? nil : .easeOut(duration: 0.17), value: visible)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pulseCameraToggle)) { _ in
            guard enabled, allowed else { return }
            if !items.isEmpty { stop(); return }
            index = 0
            items = PulsePlaylistItem.all(store: store).filter { !$0.tracks.isEmpty }
            if items.isEmpty { store.error = "Сначала добавь музыку в плейлист" }
        }
        .onChange(of: enabled && allowed) { _, ok in if !ok { stop() } }
        .onChange(of: phase) { _, p in if p == .background || (ready && p != .active) { stop() } }
        .onDisappear { stop() }
    }

    private var strip: some View {
        VStack(spacing: 7) {
            ZStack {
                ForEach(max(0,index-1)..<min(items.count,index+2), id: \.self) { i in
                    let item = items[i]
                    PulsePlaylistCover(cover: item.cover, size: 64, symbol: item.symbol, fallback: item.tracks.first)
                        .frame(width: 64,height: 64).clipShape(RoundedRectangle(cornerRadius: 13))
                        .overlay(RoundedRectangle(cornerRadius: 13).stroke(i == index ? PulseTheme.accent : .clear,lineWidth: 2))
                        .scaleEffect(i == index ? 1 : 0.64).opacity(i == index ? 1 : 0.56)
                        .offset(y: CGFloat(i-index)*59)
                }
            }.frame(height: items.count == 1 ? 66 : 164)
            .animation(reduced ? nil : .spring(response: 0.21,dampingFraction: 0.89), value: index)
            Text(items[index].name).font(.caption.bold()).lineLimit(2).multilineTextAlignment(.center)
            Text("\(index+1) / \(items.count)").font(.caption2.monospacedDigit()).foregroundStyle(PulseTheme.accent)
        }.frame(width: 98).padding(10).background(.ultraThinMaterial,in: RoundedRectangle(cornerRadius: 23))
        .allowsHitTesting(false)
    }
}

@available(iOS 18.0, *)
private struct CameraSurface: UIViewRepresentable {
    let titles: [String]
    let activate: () -> Void
    let change: (Int) -> Void
    let confirm: () -> Void
    let status: (String?) -> Void
    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }
    func makeCoordinator() -> Driver { Driver() }
    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        let driver = context.coordinator
        driver.activate = activate
        let action = AVCaptureEventInteraction(handler: { event in
            if event.phase == .ended && !driver.closed { confirm() }
        })
        view.addInteraction(action)
        driver.begin(view, titles: titles, change: change, status: status)
        return view
    }
    func updateUIView(_ view: Preview, context: Context) {}
    static func dismantleUIView(_ view: Preview, coordinator: Driver) { coordinator.stop() }

    final class Driver: NSObject, AVCaptureSessionControlsDelegate, @unchecked Sendable {
        private let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "pulse.camera.preview")
        var closed = false
        var activate: (() -> Void)?
        @MainActor func begin(_ view: Preview, titles: [String], change: @escaping (Int)->Void, status: @escaping (String?)->Void) {
            Task { @MainActor in
                let allowed = await AVCaptureDevice.requestAccess(for: .video)
                guard !closed else { return }
                guard allowed else { status("Разреши доступ к камере в настройках iPhone."); return }
                let preview = view.layer as? AVCaptureVideoPreviewLayer
                preview?.opacity = 0
                preview?.session = session
                queue.async { [self] in
                    func report(_ message: String?) {
                        DispatchQueue.main.async { [self] in if !closed { status(message) } }
                    }
                    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                          let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input)
                    else { report("Камера недоступна"); return }
                    session.automaticallyConfiguresApplicationAudioSession = false
                    session.addInput(input)
                    if session.canSetSessionPreset(.medium) { session.sessionPreset = .medium }
                    guard session.supportsControls else { report("Camera Control недоступна на этом устройстве."); return }
                    session.setControlsDelegate(self, queue: queue)
                    let picker = AVCaptureIndexPicker("Плейлисты", symbolName: "music.note.list", localizedIndexTitles: titles)
                    picker.setActionQueue(.main) { [weak self] i in if self?.closed == false { change(i) } }
                    guard session.canAddControl(picker) else { report("iOS не разрешила подключить карусель."); return }
                    session.addControl(picker)
                    session.startRunning()
                    report(session.isRunning ? nil : "Не удалось запустить камеру")
                }
            }
        }
        func stop() {
            closed = true
            queue.async { [self] in
                session.stopRunning()
                session.setControlsDelegate(nil, queue: nil)
            }
        }
        func sessionControlsDidBecomeActive(_ session: AVCaptureSession) {
            DispatchQueue.main.async { [weak self] in if self?.closed == false { self?.activate?() } }
        }
        func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) {}
        func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) { sessionControlsDidBecomeActive(session) }
        func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) {}
    }
}
#endif
