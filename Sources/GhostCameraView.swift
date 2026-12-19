import SwiftUI
import AVFoundation
import UIKit

final class CameraController: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()

    @Published var isAuthorized = false
    @Published var permissionDenied = false
    @Published var cameraPosition: AVCaptureDevice.Position = .back
    @Published var capturedImage: UIImage?
    @Published var isCapturing = false
    @Published private(set) var isCameraReady = false
    @Published private(set) var isSwitchingCamera = false
    @Published private(set) var alignmentSample: CameraPoseGuidance.Sample?

    private let poseGuidance = CameraPoseGuidance()
    private let poseVideoOutput = AVCaptureVideoDataOutput()
    private var alignmentPlayer: AVAudioPlayer?
    private var audioCleanup: Task<Void, Never>?
    private var audioIsActive = false
    @Published private(set) var cuePlaybackFailed = false

    enum Cue {
        case start, near, matched, test
        var duration: TimeInterval {
            switch self {
            case .start: return 0.23
            case .near: return 0.36
            case .matched: return 0.84
            case .test: return 1.36
            }
        }
        var tones: [(start: Double, length: Double, frequency: Double)] {
            switch self {
            case .start: return [(0, 0.07, 520), (0.11, 0.07, 520)]
            case .near: return [(0, 0.10, 740), (0.18, 0.10, 740)]
            case .matched: return [(0, 0.82, 980)]
            case .test: return [(0, 0.10, 560), (0.20, 0.10, 740), (0.38, 0.10, 740), (0.56, 0.78, 980)]
            }
        }
    }

    private let sessionQueue = DispatchQueue(label: "com.physiquetrack.camera.queue")
    private let photoOutput = AVCapturePhotoOutput()
    private var currentInput: AVCaptureDeviceInput?
    private var isConfigured = false
    private var capturePending = false

    func setPoseReference(_ image: UIImage?, angle: PhotoAngle) {
        alignmentSample = nil
        poseGuidance.setReference(image, angle: angle) { [weak self] sample in
            self?.alignmentSample = sample
        }
    }

    @discardableResult
    func playAlignmentCue(_ cue: Cue) -> Bool {
        stopAlignmentCue(deactivate: false)
        cuePlaybackFailed = false
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playback, mode: .default, options: .mixWithOthers)
            if !audioIsActive {
                try audio.setActive(true)
                audioIsActive = true
            }
            let player = try AVAudioPlayer(data: Self.wave(for: cue))
            player.prepareToPlay()
            alignmentPlayer = player
            if player.play() {
                audioCleanup = Task { @MainActor [weak self] in
                    do { try await Task.sleep(nanoseconds: UInt64((cue.duration + 0.10) * 1_000_000_000)) } catch { return }
                    self?.stopAlignmentCue()
                }
                return true
            }
        } catch {}
        stopAlignmentCue()
        cuePlaybackFailed = true
        return false
    }

    func stopAlignmentCue(deactivate: Bool = true) {
        audioCleanup?.cancel()
        audioCleanup = nil
        alignmentPlayer?.stop()
        alignmentPlayer = nil
        if deactivate && audioIsActive {
            audioIsActive = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    static func wave(for cue: Cue) -> Data {
        let rate: Int = 16_000
        let count = Int(Double(rate) * cue.duration)
        let tones = cue.tones.map { (Int($0.start * Double(rate)), Int($0.length * Double(rate)), $0.frequency) }
        var wave = Data()
        func put<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { wave.append(contentsOf: $0) }
        }
        wave.append(contentsOf: "RIFF".utf8)
        put(UInt32(36 + count * 2))
        wave.append(contentsOf: "WAVEfmt ".utf8)
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        wave.append(contentsOf: "data".utf8)
        put(UInt32(count * 2))
        for index in 0..<count {
            if let tone = tones.first(where: { index >= $0.0 && index < $0.0 + $0.1 }) {
                let i = index - tone.0
                let ramp = Double(min(i, tone.1 - 1 - i, 100)) / 100
                let value = sin(2 * Double.pi * tone.2 * Double(i) / Double(rate))
                put(Int16(value * ramp * 17_000))
            } else {
                put(Int16(0))
            }
        }
        return wave
    }

    func checkPermissionsAndStart() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            DispatchQueue.main.async { self.isAuthorized = true }
            configureAndStart()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    self.isAuthorized = granted
                    self.permissionDenied = !granted
                }
                if granted {
                    self.configureAndStart()
                }
            }
        default:
            DispatchQueue.main.async {
                self.isAuthorized = false
                self.permissionDenied = true
            }
        }
    }

    private func configureAndStart() {
        sessionQueue.async {
            if !self.isConfigured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .photo
                if !self.attachCamera(position: .back) {
                    _ = self.attachCamera(position: .front)
                }
                if !self.session.outputs.contains(where: { $0 === self.photoOutput }),
                   self.session.canAddOutput(self.photoOutput) {
                    self.session.addOutput(self.photoOutput)
                }
                if !self.session.outputs.contains(where: { $0 === self.poseVideoOutput }),
                   self.session.canAddOutput(self.poseVideoOutput) {
                    self.poseVideoOutput.alwaysDiscardsLateVideoFrames = true
                    self.poseVideoOutput.setSampleBufferDelegate(self.poseGuidance, queue: self.poseGuidance.queue)
                    self.session.addOutput(self.poseVideoOutput)
                }
                self.configurePoseConnection()
                self.session.commitConfiguration()
                self.isConfigured = self.currentInput != nil &&
                    self.session.outputs.contains(where: { $0 === self.photoOutput })
            }
            if self.isConfigured && !self.session.isRunning { self.session.startRunning() }
            self.publishCameraState()
        }
    }

    // Call only on sessionQueue inside a configuration transaction.
    @discardableResult
    private func attachCamera(position: AVCaptureDevice.Position) -> Bool {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        let previous = currentInput
        if let previous { session.removeInput(previous) }
        if session.canAddInput(input) {
            session.addInput(input)
            currentInput = input
            return true
        }
        if let previous, session.canAddInput(previous) { session.addInput(previous) }
        else { currentInput = nil }
        return false
    }

    // The pose matcher receives portrait, unmirrored pixels, like saved photos.
    private func configurePoseConnection() {
        guard let connection = poseVideoOutput.connection(with: .video) else { return }
        if connection.isVideoOrientationSupported { connection.videoOrientation = .portrait }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }

    private func publishCameraState(switchFinished: Bool = false) {
        let position = currentInput?.device.position
        let ready = session.isRunning && position != nil
        DispatchQueue.main.async {
            if let position { self.cameraPosition = position }
            self.isCameraReady = ready
            if switchFinished { self.isSwitchingCamera = false }
        }
    }

    func switchCamera() {
        guard isCameraReady, !isCapturing, !isSwitchingCamera else { return }
        isSwitchingCamera = true
        sessionQueue.async {
            defer { self.publishCameraState(switchFinished: true) }
            guard self.session.isRunning, !self.capturePending,
                  let current = self.currentInput?.device.position else { return }
            let next: AVCaptureDevice.Position = current == .back ? .front : .back
            self.session.beginConfiguration()
            _ = self.attachCamera(position: next)
            self.configurePoseConnection()
            self.session.commitConfiguration()
        }
    }

    func capturePhoto() {
        guard isCameraReady, !isSwitchingCamera, !isCapturing else { return }
        isCapturing = true
        sessionQueue.async {
            guard self.session.isRunning, !self.capturePending,
                  let connection = self.photoOutput.connection(with: .video), connection.isActive else {
                DispatchQueue.main.async { self.isCapturing = false }
                return
            }
            self.capturePending = true
            if connection.isVideoOrientationSupported { connection.videoOrientation = .portrait }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
            self.photoOutput.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
            self.publishCameraState()
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        guard error == nil, let data = photo.fileDataRepresentation(),
              let rawImage = UIImage(data: data) else {
            return
        }
        let finalImage = rawImage.normalizedUp(maxDimension: 1600)
        DispatchQueue.main.async {
            self.capturedImage = finalImage
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        sessionQueue.async {
            self.capturePending = false
            DispatchQueue.main.async { self.isCapturing = false }
        }
    }
}

final class CameraPreviewUIView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var videoPreviewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }
}

struct CameraPreviewRepresentable: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> CameraPreviewUIView {
        let view = CameraPreviewUIView()
        view.backgroundColor = .black
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: CameraPreviewUIView, context: Context) {
        if let connection = uiView.videoPreviewLayer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }
}

struct GhostCameraView: View {
    let angle: PhotoAngle
    let ghostImage: UIImage?
    let onCapture: (UIImage) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var controller = CameraController()

    @State private var ghostOpacity: Double = 0.35
    @State private var showGrid: Bool = true
    @State private var selectedTimerSeconds: Int = 0
    @State private var countdownRemaining: Int = 0
    @State private var timerTask: Task<Void, Never>?
    @State private var alignmentGate = CameraAlignmentGate()
    @State private var autoCaptureEnabled = false
    @State private var autoCaptureArmed = false
    @State private var nearNotified = false
    @State private var alignmentCaptureTask: Task<Void, Never>?

    private let timerOptions = [0, 3, 5, 10]

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let preview = controller.capturedImage {
                capturedReviewView(preview)
            } else if controller.permissionDenied {
                permissionDeniedView
            } else {
                liveCameraView
            }
        }
        .onAppear {
            controller.checkPermissionsAndStart()
        }
        .onChange(of: controller.alignmentSample) { sample in
            guard canAutoCapture, let sample,
                  ProcessInfo.processInfo.systemUptime - sample.time < 0.55 else {
                cancelAlignmentCapture()
                return
            }
            let newlyAligned = alignmentGate.update(sample)
            if !alignmentGate.isAligned { cancelAlignmentCapture(resetGate: false) }
            if newlyAligned { beginAlignmentCapture() }
            else if !alignmentGate.isAligned {
                if let error = sample.error, error <= 0.085, !nearNotified {
                    nearNotified = true
                    controller.playAlignmentCue(.near)
                } else if (sample.error ?? 1) > 0.11 {
                    nearNotified = false
                }
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                autoCaptureArmed = false
                controller.stopAlignmentCue()
            }
        }
        .onChange(of: canAutoCapture) { enabled in
            cancelAlignmentCapture()
            controller.setPoseReference(enabled ? ghostImage : nil, angle: angle)
        }
        .onDisappear {
            cancelAlignmentCapture()
            controller.setPoseReference(nil, angle: angle)
            controller.stopAlignmentCue()
            timerTask?.cancel()
            controller.stop()
        }
    }

    private var canAutoCapture: Bool {
        autoCaptureEnabled && autoCaptureArmed && ghostImage != nil && scenePhase == .active &&
            controller.isCameraReady && !controller.isSwitchingCamera && !controller.isCapturing &&
            controller.capturedImage == nil && countdownRemaining == 0
    }

    private func beginAlignmentCapture() {
        guard canAutoCapture, alignmentCaptureTask == nil else { return }
        guard controller.playAlignmentCue(.matched) else {
            autoCaptureArmed = false
            alignmentGate.reset()
            return
        }
        alignmentCaptureTask = Task { @MainActor in
            let started = ProcessInfo.processInfo.systemUptime
            let duration = CameraController.Cue.matched.duration
            while ProcessInfo.processInfo.systemUptime - started < duration {
                do { try await Task.sleep(nanoseconds: 80_000_000) } catch { return }
                guard canAutoCapture, alignmentGate.isAligned,
                      let sample = controller.alignmentSample,
                      ProcessInfo.processInfo.systemUptime - sample.time < 0.55 else {
                    cancelAlignmentCapture()
                    return
                }
            }
            guard !Task.isCancelled else { return }
            alignmentCaptureTask = nil
            controller.stopAlignmentCue()
            alignmentGate.reset()
            autoCaptureArmed = false
            controller.capturePhoto()
        }
    }

    private func cancelAlignmentCapture(resetGate: Bool = true) {
        if let alignmentCaptureTask {
            alignmentCaptureTask.cancel()
            self.alignmentCaptureTask = nil
            controller.stopAlignmentCue()
        }
        if resetGate { alignmentGate.reset() }
    }

    private var liveCameraView: some View {
        ZStack {
            cameraBackdrop
                .ignoresSafeArea()
                .allowsHitTesting(false)

            if countdownRemaining > 0 {
                Text("\(countdownRemaining)")
                    .font(.system(size: 110, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.8), radius: 12)
                    .transition(.scale)
            }

            VStack {
                topBar
                switchCameraControl
                Spacer()
                bottomControls
            }
            .padding()
        }
    }

    private var cameraBackdrop: some View {
        GeometryReader { viewport in
            let size = viewport.size
            ZStack {
                CameraPreviewRepresentable(session: controller.session)
                    .frame(width: size.width, height: size.height)
                if let ghost = ghostImage, ghostOpacity > 0.01 {
                    Image(uiImage: ghost)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                        .opacity(ghostOpacity)
                        .accessibilityHidden(true)
                }
                if showGrid {
                    CameraGridOverlay()
                        .frame(width: size.width, height: size.height)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                timerTask?.cancel()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
            }

            Spacer()

            Text("زاوية: \(angle.arabicTitle)")
                .font(.subheadline.bold())
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())

            Spacer()

            Button {
                showGrid.toggle()
            } label: {
                Image(systemName: showGrid ? "grid" : "grid.circle")
                    .font(.headline)
                    .foregroundColor(showGrid ? .accentColor : .white)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
            }
        }
        .padding(.top, 8)
    }

    private var switchCameraControl: some View {
        Button {
            autoCaptureArmed = false
            controller.stopAlignmentCue()
            controller.switchCamera()
        } label: {
            Label {
                if controller.cameraPosition == .back { Text("التبديل إلى الكاميرا الأمامية") }
                else { Text("التبديل إلى الكاميرا الخلفية") }
            } icon: {
                Image(systemName: "camera.rotate")
            }
            .font(.footnote.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(.black.opacity(0.7), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!controller.isCameraReady || controller.isCapturing || controller.isSwitchingCamera || countdownRemaining > 0)
    }

    private var bottomControls: some View {
        VStack(spacing: 16) {
            if ghostImage != nil {
                Button {
                    autoCaptureEnabled.toggle()
                    autoCaptureArmed = false
                    nearNotified = false
                    controller.stopAlignmentCue()
                } label: {
                    Label("التقاط تلقائي عند التطابق", systemImage: autoCaptureEnabled ? "checkmark.circle.fill" : "circle")
                        .font(.footnote.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(.black.opacity(0.7), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(autoCaptureEnabled ? .isSelected : [])
                HStack(spacing: 10) {
                    if canAutoCapture {
                        if alignmentGate.isAligned {
                            Text("cueHold", tableName: "CameraAndFrame").font(.caption)
                        } else {
                            Text("cueSearching", tableName: "CameraAndFrame").font(.caption)
                        }
                    } else if autoCaptureEnabled {
                        Text("cuePress", tableName: "CameraAndFrame").font(.caption)
                    }
                    Button { controller.playAlignmentCue(.test) } label: {
                        Label {
                            Text("cueTest", tableName: "CameraAndFrame")
                        } icon: { Image(systemName: "speaker.wave.2") }
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("camera-cue-test")
                    .disabled(autoCaptureArmed || controller.isCapturing || countdownRemaining > 0)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .background(.black.opacity(0.68), in: Capsule())
                if controller.cuePlaybackFailed {
                    Text("cueFailed", tableName: "CameraAndFrame")
                        .font(.caption).foregroundStyle(.white)
                        .padding(8).background(.black.opacity(0.72), in: Capsule())
                }
                HStack(spacing: 12) {
                    Image(systemName: "person.2.fill")
                        .foregroundColor(.white.opacity(0.85))
                    Slider(value: $ghostOpacity, in: 0...0.75)
                        .tint(.accentColor)
                    Text("\(Int(ghostOpacity * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.white)
                        .frame(width: 38)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            } else {
                Text("أول صورة لهذه الزاوية — ستُستخدم كمرجع شفاف في المرة القادمة")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.9))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.55), in: Capsule())
            }

            // Timer selector
            HStack(spacing: 8) {
                Image(systemName: "timer")
                    .foregroundColor(.white)
                ForEach(timerOptions, id: \.self) { sec in
                    Button {
                        selectedTimerSeconds = sec
                    } label: {
                        Text(sec == 0 ? String(localized: "فوري") : String(localized: "\(sec)ث"))
                            .font(.caption.bold())
                            .foregroundColor(selectedTimerSeconds == sec ? .black : .white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                selectedTimerSeconds == sec ? Color.accentColor : Color.white.opacity(0.18),
                                in: Capsule()
                            )
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())

            HStack {
                Color.clear.frame(width: 48, height: 48)
                Spacer()

                Button {
                    triggerCapture()
                } label: {
                    ZStack {
                        Circle()
                            .stroke(Color.white, lineWidth: 4)
                            .frame(width: 74, height: 74)
                        Circle()
                            .fill(countdownRemaining > 0 ? Color.red : Color.white)
                            .frame(width: 62, height: 62)
                    }
                }
                .accessibilityLabel(countdownRemaining > 0 ? Text("إلغاء المؤقت") : Text("التقاط صورة"))
                .disabled(!controller.isCameraReady || controller.isCapturing || controller.isSwitchingCamera)

                Spacer()
                Color.clear.frame(width: 48, height: 48)
            }
            .padding(.bottom, 12)
        }
    }

    private func triggerCapture() {
        cancelAlignmentCapture()
        if countdownRemaining == 0 && autoCaptureEnabled && ghostImage != nil {
            if autoCaptureArmed {
                autoCaptureArmed = false
                controller.stopAlignmentCue()
            } else {
                nearNotified = false
                if controller.playAlignmentCue(.start) { autoCaptureArmed = true }
            }
            return
        }
        if countdownRemaining > 0 {
            timerTask?.cancel()
            countdownRemaining = 0
            return
        }

        controller.playAlignmentCue(.start)
        if selectedTimerSeconds == 0 {
            let feedback = UIImpactFeedbackGenerator(style: .medium)
            feedback.impactOccurred()
            controller.capturePhoto()
            return
        }

        countdownRemaining = selectedTimerSeconds
        timerTask?.cancel()
        timerTask = Task {
            let haptic = UIImpactFeedbackGenerator(style: .light)
            while countdownRemaining > 0 {
                if Task.isCancelled { return }
                haptic.impactOccurred()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                await MainActor.run {
                    countdownRemaining -= 1
                }
            }
            await MainActor.run {
                let snapHaptic = UIImpactFeedbackGenerator(style: .heavy)
                snapHaptic.impactOccurred()
                controller.capturePhoto()
            }
        }
    }

    private func capturedReviewView(_ image: UIImage) -> some View {
        ZStack {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .ignoresSafeArea()

            VStack {
                Spacer()
                HStack(spacing: 20) {
                    Button {
                        controller.capturedImage = nil
                    } label: {
                        Label("إعادة الالتقاط", systemImage: "arrow.counterclockwise")
                            .font(.headline)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }

                    Button {
                        onCapture(image)
                        dismiss()
                    } label: {
                        Label("اعتماد الصورة", systemImage: "checkmark")
                            .font(.headline)
                            .foregroundColor(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding()
                .background(.black.opacity(0.55))
            }
        }
    }

    private var permissionDeniedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill")
                .font(.system(size: 48))
                .foregroundColor(.accentColor)
            Text("لا يوجد إذن للوصول إلى الكاميرا")
                .font(.headline)
                .foregroundColor(.white)
            Text("يرجى تفعيل صلاحية الكاميرا من إعدادات الآيفون لاستخدام كاميرا التطابق.")
                .font(.subheadline)
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            HStack(spacing: 12) {
                Button("إغلاق") { dismiss() }
                    .buttonStyle(.bordered)
                Button("فتح الإعدادات") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
    }
}

struct CameraGridOverlay: View {
    var body: some View {
        GeometryReader { geo in
            Path { path in
                let w = geo.size.width
                let h = geo.size.height
                path.move(to: CGPoint(x: w / 3, y: 0))
                path.addLine(to: CGPoint(x: w / 3, y: h))
                path.move(to: CGPoint(x: 2 * w / 3, y: 0))
                path.addLine(to: CGPoint(x: 2 * w / 3, y: h))
                path.move(to: CGPoint(x: 0, y: h / 3))
                path.addLine(to: CGPoint(x: w, y: h / 3))
                path.move(to: CGPoint(x: 0, y: 2 * h / 3))
                path.addLine(to: CGPoint(x: w, y: 2 * h / 3))
                // Center vertical alignment guide
                path.move(to: CGPoint(x: w / 2, y: 0))
                path.addLine(to: CGPoint(x: w / 2, y: h))
            }
            .stroke(Color.white.opacity(0.22), lineWidth: 0.8)
        }
    }
}
