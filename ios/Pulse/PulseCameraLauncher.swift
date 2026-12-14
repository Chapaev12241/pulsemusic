#if os(iOS)
import SwiftUI
import AVKit
import AVFoundation

@available(iOS 18.0, *)
struct PulseCameraLauncher: View {
    let store: PulseStore
    @AppStorage("pulse_camera_lab") private var enabled = true
    @State private var choices: [PulsePlaylistItem] = []
    @State private var showing = false
    var body: some View {
        if enabled {
            Button {
                choices = PulsePlaylistItem.all(store: store).filter { !$0.tracks.isEmpty }
                showing = true
            } label: {
                Image(systemName: "camera.fill").frame(width: 40,height: 40).background(PulseTheme.panel,in: Circle())
            }.buttonStyle(.plain).accessibilityLabel("Camera Control")
            .fullScreenCover(isPresented: $showing, onDismiss: { choices = [] }) {
                CameraCarousel(items: choices) { item in
                    if let first = item.tracks.first { store.play(first, within: item.tracks) }
                }
            }
        }
    }
}

@available(iOS 18.0, *)
private struct CameraCarousel: View {
    let items: [PulsePlaylistItem]
    let play: (PulsePlaylistItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var index = 0
    @State private var ready = false
    @State private var problem: String?
    @State private var closing = false
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !items.isEmpty && problem == nil && !closing {
                CameraSurface(titles: items.map(\.name), change: { i in
                    if items.indices.contains(i), i != index { index = i; PulseHaptics.fire(.navigation) }
                }, confirm: {
                    guard ready, !closing, phase == .active, items.indices.contains(index) else { return }
                    closing = true
                    PulseHaptics.fire(.track)
                    play(items[index])
                    dismiss()
                }, status: { error in problem = error; ready = error == nil })
                .ignoresSafeArea()
            }
            LinearGradient(colors: [.black.opacity(0.7), .black.opacity(0.25), .black.opacity(0.92)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 18) {
                HStack {
                    Label("Camera Control", systemImage: "camera.fill").font(.headline)
                    Spacer()
                    Button { closing = true; dismiss() } label: {
                        Image(systemName: "xmark").frame(width: 44,height: 44).background(.thinMaterial,in: Circle())
                    }.accessibilityLabel("Закрыть")
                }.padding(.horizontal)
                Spacer()
                if items.isEmpty { Text("Сначала добавь музыку в плейлист") }
                else if let problem { Text(problem).padding() }
                else if !ready { ProgressView() }
                else {
                    GeometryReader { geo in
                        let side = min(210,geo.size.width * 0.51)
                        ZStack {
                            ForEach(max(0,index-2)..<min(items.count,index+3), id: \.self) { i in
                                let item = items[i]
                                PulsePlaylistCover(cover: item.cover, size: side, symbol: item.symbol, fallback: item.tracks.first)
                                    .frame(width: side,height: side).clipShape(RoundedRectangle(cornerRadius: 24))
                                    .scaleEffect(i == index ? 1 : 0.78)
                                    .opacity(i == index ? 1 : 0.55)
                                    .offset(x: CGFloat(i-index) * side * 0.97)
                            }
                        }.frame(width: geo.size.width,height: geo.size.height)
                        .animation(reduced ? nil : .spring(response: 0.26,dampingFraction: 0.86),value: index)
                    }.frame(height: 216)
                    Text(items[index].name).font(.title2.bold()).lineLimit(1)
                    Text("\(index+1) / \(items.count)").monospacedDigit().foregroundStyle(PulseTheme.accent)
                    Text("Слегка нажми и проведи по Camera Control.\nНажми до конца, чтобы слушать.").font(.subheadline)
                }
                Spacer()
            }.multilineTextAlignment(.center).foregroundStyle(.white)
        }.preferredColorScheme(.dark)
        .onChange(of: phase) { _, value in
            if value == .background { closing = true; dismiss() }
        }
    }
}

@available(iOS 18.0, *)
private struct CameraSurface: UIViewRepresentable {
    let titles: [String]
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
        @MainActor func begin(_ view: Preview, titles: [String], change: @escaping (Int)->Void, status: @escaping (String?)->Void) {
            Task { @MainActor in
                let allowed = await AVCaptureDevice.requestAccess(for: .video)
                guard !closed else { return }
                guard allowed else { status("Разреши доступ к камере в настройках iPhone."); return }
                let preview = view.layer as? AVCaptureVideoPreviewLayer
                preview?.videoGravity = .resizeAspectFill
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
        func sessionControlsDidBecomeActive(_ session: AVCaptureSession) {}
        func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) {}
        func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) {}
        func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) {}
    }
}
#endif
