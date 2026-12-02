import AVFoundation
import AVKit
import QuickLookThumbnailing
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum FileMediaKind: Equatable {
    case image
    case video
    case audio

    init?(url: URL) {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return nil }
        if type.conforms(to: .image) {
            self = .image
        } else if type.conforms(to: .movie) || type.conforms(to: .video) {
            self = .video
        } else if type.conforms(to: .audio) {
            self = .audio
        } else {
            return nil
        }
    }
}

struct MediaPreview: Identifiable {
    let url: URL
    let kind: FileMediaKind
    var id: URL { url }
}

struct FileThumbnail: View {
    let url: URL
    let kind: FileMediaKind?
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9)
                .fill(Color.secondary.opacity(0.12))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: fallbackSymbol)
                    .font(.system(size: 24))
                    .foregroundStyle(.secondary)
            }
            if kind == .video {
                Image(systemName: "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(8)
                    .background(.black.opacity(0.55), in: Circle())
            } else if kind == .audio {
                Image(systemName: "waveform")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.tint)
            }
        }
        .frame(width: 72, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .task(id: url) {
            guard kind == .image || kind == .video else { return }
            image = await thumbnail(for: url)
        }
        .accessibilityHidden(true)
    }

    private var fallbackSymbol: String {
        switch kind {
        case .image: "photo"
        case .video: "video"
        case .audio: "music.note"
        case nil: "doc"
        }
    }

    private func thumbnail(for url: URL) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let request = QLThumbnailGenerator.Request(
                fileAt: url,
                size: CGSize(width: 144, height: 112),
                scale: UIScreen.main.scale,
                representationTypes: .thumbnail
            )
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                continuation.resume(returning: representation?.uiImage)
            }
        }
    }
}

struct MediaPreviewView: View {
    let item: MediaPreview
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch item.kind {
                case .image:
                    ImagePreviewView(url: item.url)
                case .video:
                    VideoMediaView(url: item.url)
                case .audio:
                    AudioMediaView(url: item.url)
                }
            }
            .background(Color.black)
            .navigationTitle(item.url.lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct ImagePreviewView: View {
    let url: URL

    var body: some View {
        if let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("图片预览")
        } else {
            ContentUnavailableView("无法打开图片", systemImage: "photo.badge.exclamationmark")
        }
    }
}

private final class VideoPlayback: ObservableObject {
    let player: AVPlayer

    init(url: URL) {
        player = AVPlayer(url: url)
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
    }

    deinit {
        player.pause()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

private struct VideoMediaView: View {
    @StateObject private var playback: VideoPlayback

    init(url: URL) {
        _playback = StateObject(wrappedValue: VideoPlayback(url: url))
    }

    var body: some View {
        VideoPlayer(player: playback.player)
            .ignoresSafeArea(edges: .bottom)
    }
}

private final class AudioPlayback: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var isPlaying = false
    @Published var currentTime: TimeInterval = 0
    @Published var duration: TimeInterval = 0
    @Published var error: String?
    private var player: AVAudioPlayer?
    private var timer: Timer?

    init(url: URL) {
        super.init()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            player = try AVAudioPlayer(contentsOf: url)
            player?.delegate = self
            player?.prepareToPlay()
            duration = player?.duration ?? 0
        } catch {
            self.error = "无法播放此音频：\(error.localizedDescription)"
        }
    }

    func toggle() {
        guard let player, error == nil else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
            stopTimer()
        } else {
            if player.currentTime >= player.duration { player.currentTime = 0 }
            player.play()
            isPlaying = true
            startTimer()
        }
    }

    func seek(to fraction: Double) {
        guard let player else { return }
        player.currentTime = max(0, min(1, fraction)) * player.duration
        currentTime = player.currentTime
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        isPlaying = false
        currentTime = player.duration
        stopTimer()
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, let player = self.player else { return }
            self.currentTime = player.currentTime
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    deinit {
        player?.stop()
        stopTimer()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

private struct AudioMediaView: View {
    @StateObject private var playback: AudioPlayback

    init(url: URL) {
        _playback = StateObject(wrappedValue: AudioPlayback(url: url))
    }

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: 104))
                .foregroundStyle(.tint)
            if let error = playback.error {
                Text(error)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding()
            } else {
                Slider(
                    value: Binding(
                        get: { playback.duration > 0 ? playback.currentTime / playback.duration : 0 },
                        set: { playback.seek(to: $0) }
                    )
                )
                HStack {
                    Text(durationText(playback.currentTime))
                    Spacer()
                    Text(durationText(playback.duration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                Button {
                    playback.toggle()
                } label: {
                    Image(systemName: playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 66))
                }
                .accessibilityLabel(playback.isPlaying ? "暂停" : "播放")
            }
            Spacer()
        }
        .padding(28)
    }

    private func durationText(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "0:00" }
        return String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}
