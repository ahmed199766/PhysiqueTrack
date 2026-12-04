import SwiftUI
import AVFoundation
import UIKit
import Vision
import Combine

final class CameraController: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()

    @Published var isAuthorized = false
    @Published var permissionDenied = false
    @Published var cameraPosition: AVCaptureDevice.Position = .back
    @Published var capturedImage: UIImage?
    @Published var isCapturing = false

    @Published private(set) var alignmentError: Double?
    @Published private(set) var referenceReady = false
    private let videoOutput = AVCaptureVideoDataOutput()
    private let visionQueue = DispatchQueue(label: "com.physiquetrack.pose", qos: .userInitiated)
    private typealias Joint = VNHumanBodyPoseObservation.JointName
    private var reference: [Joint: CGPoint]?
    private var referenceAngle: PhotoAngle = .front
    private var lastFrame: TimeInterval = 0
    private var player: AVAudioPlayer?
    private let sessionQueue = DispatchQueue(label: "com.physiquetrack.camera.queue")
    private let photoOutput = AVCapturePhotoOutput()
    private var currentInput: AVCaptureDeviceInput?
    private var isConfigured = false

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
                self.attachCamera(position: self.cameraPosition)
                if self.session.canAddOutput(self.photoOutput) {
                    self.session.addOutput(self.photoOutput)
                }
                self.videoOutput.alwaysDiscardsLateVideoFrames = true
                self.videoOutput.setSampleBufferDelegate(self, queue: self.visionQueue)
                if self.session.canAddOutput(self.videoOutput) {
                    self.session.addOutput(self.videoOutput)
                }
                self.configureConnections(position: self.cameraPosition)
                self.session.commitConfiguration()
                self.isConfigured = true
            }
            if !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    private func attachCamera(position: AVCaptureDevice.Position) {
        if let existing = currentInput {
            session.removeInput(existing)
        }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            return
        }
        session.addInput(input)
        currentInput = input
    }

    func switchCamera() {
        let nextPosition: AVCaptureDevice.Position = (cameraPosition == .back) ? .front : .back
        DispatchQueue.main.async { self.cameraPosition = nextPosition }
        sessionQueue.async {
            self.session.beginConfiguration()
            self.attachCamera(position: nextPosition)
            self.configureConnections(position: nextPosition)
            self.session.commitConfiguration()
        }
    }

    func capturePhoto() {
        sessionQueue.async {
            guard self.session.isRunning else { return }
            DispatchQueue.main.async { self.isCapturing = true }
            let settings = AVCapturePhotoSettings()
            if let connection = self.photoOutput.connection(with: .video),
               connection.isVideoOrientationSupported {
                connection.videoOrientation = .portrait
            }
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    private func configureConnections(position: AVCaptureDevice.Position) {
        for output in [photoOutput as AVCaptureOutput, videoOutput as AVCaptureOutput] {
            guard let connection = output.connection(with: .video) else { continue }
            if connection.isVideoOrientationSupported { connection.videoOrientation = .portrait }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
        }
    }

    func setReference(_ image: UIImage?, angle: PhotoAngle) {
        let cg = image?.normalizedUp().cgImage
        visionQueue.async {
            self.referenceAngle = angle
            self.reference = nil
            if let cg {
                let request = VNDetectHumanBodyPoseRequest()
                let handler = VNImageRequestHandler(cgImage: cg, orientation: .up)
                if (try? handler.perform([request])) != nil {
                    self.reference = Self.points(request.results?.first, width: cg.width, height: cg.height)
                }
            }
            let ready = self.reference != nil
            DispatchQueue.main.async { self.referenceReady = ready; self.alignmentError = nil }
        }
    }

    private static func points(_ observation: VNHumanBodyPoseObservation?, width: Int, height: Int) -> [Joint: CGPoint]? {
        guard width > 0, height > 0,
              let observed = try? observation?.recognizedPoints(.all) else { return nil }
        let aspect = CGFloat(width) / CGFloat(height)
        let sx = max(1, aspect / 0.75)
        let sy = max(1, 0.75 / aspect)
        var result: [Joint: CGPoint] = [:]
        for joint in [Joint.nose, .neck, .root, .leftShoulder, .rightShoulder, .leftHip, .rightHip, .leftElbow, .rightElbow] {
            if let p = observed[joint], p.confidence >= 0.45 {
                result[joint] = CGPoint(x: (p.location.x - 0.5) * sx + 0.5, y: (p.location.y - 0.5) * sy + 0.5)
            }
        }
        guard result[.neck] != nil, result.count >= 4 else { return nil }
        return result
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let reference, now - lastFrame >= 0.2 else { return }
        lastFrame = now
        var error: Double?
        if let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let request = VNDetectHumanBodyPoseRequest()
            let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
            if (try? handler.perform([request])) != nil,
               let live = Self.points(request.results?.first, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)) {
                let shared = reference.keys.filter { live[$0] != nil }
                if shared.count >= 4, shared.count * 4 >= reference.count * 3 {
                    let distances = shared.compactMap { joint -> Double? in
                        guard let a = reference[joint], let b = live[joint] else { return nil }
                        return Double(hypot((a.x - b.x) * 0.75, a.y - b.y))
                    }
                    if let worst = distances.max() {
                        error = max(distances.reduce(0, +) / Double(distances.count), worst * 0.5)
                    }
                    if referenceAngle == .side {
                        if let rn = reference[.nose], let rc = reference[.neck], let ln = live[.nose], let lc = live[.neck],
                           abs(rn.x - rc.x) > 0.01, abs(ln.x - lc.x) > 0.01 {
                            if (rn.x - rc.x) * (ln.x - lc.x) < 0 { error = 1 }
                        } else { error = nil }
                    }
                }
            }
        }
        let sample = error
        DispatchQueue.main.async { self.alignmentError = sample }
    }

    func beep(ready: Bool = false) {
        let rate = 22050
        let count = ready ? 5500 : 1650
        let frequency = ready ? 1200.0 : 660.0
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        put(UInt32(36 + count * 2))
        data.append(contentsOf: "WAVEfmt ".utf8)
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: "data".utf8)
        put(UInt32(count * 2))
        for i in 0..<count {
            let envelope = max(0, min(1, min(Double(i) / 100, Double(count - i - 1) / 100)))
            put(Int16(sin(2 * Double.pi * frequency * Double(i) / Double(rate)) * envelope * 11000))
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default)
            player = try AVAudioPlayer(data: data)
            player?.play()
        } catch { /* Manual capture remains available. */ }
    }

    func silence() { player?.stop() }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        DispatchQueue.main.async { self.isCapturing = false }
        guard error == nil, let data = photo.fileDataRepresentation(),
              let rawImage = UIImage(data: data) else {
            return
        }
        let finalImage = rawImage.normalizedUp(maxDimension: 1600)
        DispatchQueue.main.async {
            self.capturedImage = finalImage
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
        if let c = view.videoPreviewLayer.connection {
            if c.isVideoOrientationSupported { c.videoOrientation = .portrait }
            if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = false }
        }
        return view
    }

    func updateUIView(_ uiView: CameraPreviewUIView, context: Context) {
        uiView.videoPreviewLayer.session = session
        if let c = uiView.videoPreviewLayer.connection {
            if c.isVideoOrientationSupported { c.videoOrientation = .portrait }
            if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = false }
        }
    }
}

struct GhostCameraView: View {
    let angle: PhotoAngle
    let ghostImage: UIImage?
    let onCapture: (UIImage) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = CameraController()

    @State private var ghostOpacity: Double = 0.35
    @State private var showGrid: Bool = true
    @State private var selectedTimerSeconds: Int = 0
    @State private var countdownRemaining: Int = 0
    @State private var timerTask: Task<Void, Never>?

    @State private var soundEnabled = true
    @State private var ready = false
    @State private var alignedSince: TimeInterval?
    @State private var lastBeep: TimeInterval = 0
    @State private var lastSample: TimeInterval = 0
    private let freshness = Timer.publish(every: 0.3, on: .main, in: .common).autoconnect()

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
            controller.setReference(ghostImage, angle: angle)
            controller.checkPermissionsAndStart()
        }
        .onReceive(controller.$alignmentError) { error in
            updateAlignment(error)
        }
        .onReceive(freshness) { _ in
            if ProcessInfo.processInfo.systemUptime - lastSample > 0.8 {
                ready = false
                alignedSince = nil
            }
        }
        .onChange(of: controller.cameraPosition) { _ in
            ready = false
            alignedSince = nil
        }
        .onDisappear {
            timerTask?.cancel()
            controller.silence()
            controller.stop()
        }
    }

    private var liveCameraView: some View {
        ZStack {
            GeometryReader { geo in
                let width = min(geo.size.width, geo.size.height * 0.75)
                let height = width / 0.75
                ZStack {
                    CameraPreviewRepresentable(session: controller.session)
                    if let ghost = ghostImage, ghostOpacity > 0.01 {
                        Image(uiImage: ghost)
                            .resizable().scaledToFill()
                            .frame(width: width, height: height)
                            .opacity(ghostOpacity)
                            .allowsHitTesting(false)
                    }
                    if showGrid { CameraGridOverlay().allowsHitTesting(false) }
                }
                .frame(width: width, height: height)
                .clipped()
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .ignoresSafeArea()

            if countdownRemaining > 0 {
                Text("\(countdownRemaining)")
                    .font(.system(size: 110, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.8), radius: 12)
                    .transition(.scale)
            }

            VStack {
                topBar
                Spacer()
                bottomControls
            }
            .padding()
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

    private func updateAlignment(_ error: Double?) {
        let now = ProcessInfo.processInfo.systemUptime
        lastSample = now
        guard controller.capturedImage == nil, !controller.isCapturing, countdownRemaining == 0,
              let error, controller.referenceReady else {
            ready = false; alignedSince = nil
            return
        }
        if error <= 0.035 {
            if alignedSince == nil { alignedSince = now }
            if !ready, now - (alignedSince ?? now) >= 0.8 {
                ready = true
                if soundEnabled { controller.beep(ready: true) }
            }
            return
        }
        if ready && error < 0.05 { return }
        ready = false; alignedSince = nil
        let interval = error < 0.07 ? 0.3 : (error < 0.14 ? 0.6 : 1.2)
        if soundEnabled, now - lastBeep >= interval {
            lastBeep = now
            controller.beep()
        }
    }

    private var bottomControls: some View {
        VStack(spacing: 16) {
            if ghostImage != nil {
                HStack {
                    if controller.referenceReady {
                        Label(ready ? String(localized: "تطابق جيد") : String(localized: "اضبط وضعيتك"),
                              systemImage: ready ? "checkmark.circle.fill" : "figure.stand")
                            .foregroundColor(ready ? .green : .white)
                    } else {
                        Text("تعذر تحديد وضعية المرجع").foregroundColor(.white)
                    }
                    Spacer()
                    Button {
                        soundEnabled.toggle()
                        if !soundEnabled { controller.silence() }
                    } label: {
                        Image(systemName: soundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .foregroundColor(.white)
                    }
                    .accessibilityLabel(soundEnabled ? Text("إيقاف الصوت") : Text("تشغيل الصوت"))
                }
                .font(.caption.bold())
                .padding(10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
            if ghostImage != nil {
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
                .disabled(controller.isCapturing)

                Spacer()

                Button {
                    controller.switchCamera()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                        .font(.title3)
                        .foregroundColor(.white)
                        .frame(width: 48, height: 48)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }
            .padding(.bottom, 12)
        }
    }

    private func triggerCapture() {
        if countdownRemaining > 0 {
            timerTask?.cancel()
            countdownRemaining = 0
            return
        }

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
                if soundEnabled { controller.beep() }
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
