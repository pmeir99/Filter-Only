import AVKit
import SwiftUI

struct PlaybackSource {
    let asset: AVURLAsset
    let converted: Bool

    static func prepare(_ result: ResultFile, convert: Bool = false) async throws -> PlaybackSource {
        guard result.summary.video != nil, let output = result.output, output.isFileURL,
              result.summary.decision == "Clear" || result.summary.decision == "Masked" else {
            throw FilterError.message("A completed filtered movie is required.")
        }
        let folder = result.log.deletingLastPathComponent()
        let cache = folder.appendingPathComponent("playback.mov")
        func asset(_ url: URL) -> AVURLAsset {
            AVURLAsset(url: url, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: cache.path) { return PlaybackSource(asset: asset(cache), converted: true) }
        let originalOutput = asset(output)
        if !convert, (try? await directlyPlayable(originalOutput)) == true {
            return PlaybackSource(asset: originalOutput, converted: false)
        }
        try Task.checkCancellation()
        let stage = folder.appendingPathComponent("playback-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        // Use only the completed output. A clear WebM keeps its original codec
        // for export, while local playback can use the bundled decoder.
        let native = try await ExtraMedia.decode(output, folder: stage, video: true)
        try Task.checkCancellation()
        do { try fm.moveItem(at: native, to: cache) }
        catch { if !fm.fileExists(atPath: cache.path) { throw error } }
        return PlaybackSource(asset: asset(cache), converted: true)
    }

    private static func directlyPlayable(_ asset: AVURLAsset) async throws -> Bool {
        guard try await asset.load(.isPlayable) else { return false }
        let video = try await asset.loadTracks(withMediaType: .video)
        guard !video.isEmpty else { return false }
        let audio = try await asset.loadTracks(withMediaType: .audio)
        for track in video + audio {
            guard try await track.load(.isPlayable) else { return false }
        }
        return true
    }
}

@MainActor final class InlinePlayback: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var preparing = false
    @Published private(set) var issue: String?
    private var session = UUID()
    private var pending: Task<Void, Never>?
    private var status: NSKeyValueObservation?
    private var end: NSObjectProtocol?
    private var failed: NSObjectProtocol?

    func stop() {
        session = UUID()
        pending?.cancel()
        pending = nil
        status?.invalidate()
        status = nil
        if let end { NotificationCenter.default.removeObserver(end) }
        if let failed { NotificationCenter.default.removeObserver(failed) }
        end = nil
        failed = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        preparing = false
        issue = nil
    }

    func start(_ result: ResultFile, convert: Bool = false) {
        stop()
        let id = session
        preparing = true
        pending = Task {
            do {
                let source = try await PlaybackSource.prepare(result, convert: convert)
                try Task.checkCancellation()
                guard session == id else { return }
                let item = AVPlayerItem(asset: source.asset)
                let newPlayer = AVPlayer(playerItem: item)
                newPlayer.allowsExternalPlayback = false
                player = newPlayer
                pending = nil
                status = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                    Task { @MainActor in
                        guard let self, self.session == id else { return }
                        if item.status == .readyToPlay {
                            self.preparing = false
                        } else if item.status == .failed {
                            self.playbackFailed(result, source: source, error: item.error)
                        }
                    }
                }
                failed = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] note in
                    let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                    Task { @MainActor in
                        guard let self, self.session == id else { return }
                        self.playbackFailed(result, source: source, error: error)
                    }
                }
                end = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.session == id else { return }
                        self.stop()
                    }
                }
                newPlayer.play()
            } catch {
                guard session == id, !Task.isCancelled else { return }
                stop()
                issue = error.localizedDescription
            }
        }
    }

    private func playbackFailed(_ result: ResultFile, source: PlaybackSource, error: Error?) {
        if !source.converted {
            start(result, convert: true)
        } else {
            stop()
            issue = error?.localizedDescription ?? "Unable to play the filtered movie."
        }
    }
}

struct InlineMovie<Poster: View>: View {
    let result: ResultFile
    @ViewBuilder let poster: () -> Poster
    @StateObject private var playback = InlinePlayback()
    @Environment(\.controlActiveState) private var windowState

    var body: some View {
        ZStack {
            if let player = playback.player {
                VideoPlayer(player: player)
                    .accessibilityLabel("Filtered video")
            } else {
                poster()
                if let issue = playback.issue {
                    VStack {
                        Text(issue).font(.callout).multilineTextAlignment(.center)
                        Button("Retry playback") { playback.start(result) }
                    }.padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                } else if !playback.preparing {
                    InlinePlayButton(label: "Play filtered video", identifier: "playFilteredMovie") { playback.start(result) }
                }
            }
            if playback.preparing {
                ProgressView("Preparing playback").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .onChange(of: windowState) { _, state in
            if state == .inactive { playback.stop() }
        }
        .onChange(of: result.id) { _, _ in playback.stop() }
        .onDisappear { playback.stop() }
    }
}

struct InlinePlayButton: View {
    let label, identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "play.fill").font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white).padding(.leading, 3)
                .frame(width: 62, height: 62)
                .background(.black.opacity(0.7), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(label)
        .help(label)
    }
}
