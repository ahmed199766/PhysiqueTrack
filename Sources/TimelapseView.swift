import AVKit
import SwiftUI

struct TimelapseView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var pro: ProAccess
    @Environment(\.dismiss) private var dismiss
    @State var angle: PhotoAngle
    @State private var blurFaces = false
    @State private var secondsPerPhoto: Double = 0.5
    @State private var showingPro = false
    @State private var export: Task<Void, Never>?
    @State private var video: URL?
    @State private var player: AVPlayer?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Picker("الزاوية", selection: $angle) {
                    ForEach(PhotoAngle.allCases) { Text($0.arabicTitle).tag($0) }
                }
                Toggle("طمس الوجه بالفيديو", isOn: $blurFaces)
                Picker("مدة عرض الصورة", selection: $secondsPerPhoto) {
                    Text("0.5 s").tag(0.5)
                    Text("1 s").tag(1.0)
                    Text("2 s").tag(2.0)
                }
                Text("عدد الصور: \(store.timelapsePhotos(for: angle).count)")
                    .foregroundStyle(.secondary)
            } footer: {
                Text("الفيديو يستخدم صور الزاوية المختارة من الأقدم للأحدث. إذا اخترت الطمس، راجع المعاينة قبل المشاركة.")
            }
            .disabled(export != nil)
            .onChange(of: angle) { _ in clearVideo() }
            .onChange(of: blurFaces) { _ in clearVideo() }
            .onChange(of: secondsPerPhoto) { _ in clearVideo() }

            if let export {
                ProgressView("جاري إنشاء الفيديو…")
                Button("إلغاء") { export.cancel() }
            } else if pro.unlocked {
                Button("إنشاء فيديو") { startExport() }
                    .disabled(store.timelapsePhotos(for: angle).count < 2)
            } else {
                Button("فتح PhysiqueTrack Pro") { showingPro = true }
            }

            if pro.unlocked, let video, let player {
                Section {
                    VideoPlayer(player: player).frame(height: 280)
                    ShareLink(item: video) { Label("مشاركة الفيديو", systemImage: "square.and.arrow.up") }
                }
            }
        }
        .navigationTitle("فيديو التطور")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("إغلاق") { dismiss() }
            }
        }
        .sheet(isPresented: $showingPro) { NavigationStack { ProPaywall() } }
        .alert("PhysiqueTrack", isPresented: Binding(
            get: { error != nil },
            set: { if !$0 { error = nil } }
        )) {
            Button("حسناً", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
        .onDisappear {
            export?.cancel()
            clearVideo()
        }
    }

    private func startExport() {
        clearVideo()
        let photos = store.timelapsePhotos(for: angle)
        let redact = blurFaces
        let duration = secondsPerPhoto
        export = Task { @MainActor in
            defer { export = nil }
            do {
                let output = try await pro.exportVideo(photos: photos, blurFaces: redact, secondsPerPhoto: duration)
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: output)
                    return
                }
                video = output
                player = AVPlayer(url: output)
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func clearVideo() {
        player?.pause()
        player = nil
        if let video { try? FileManager.default.removeItem(at: video) }
        video = nil
    }
}
