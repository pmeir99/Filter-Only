import AVKit
import SwiftUI

enum MovieVersion: String { case filtered, original }

struct PlaybackSource {
    let asset: AVURLAsset
    let converted: Bool

    static func prepare(_ result: ResultFile, version: MovieVersion = .filtered, convert: Bool = false) async throws -> PlaybackSource {
        let media: URL
        switch version {
        case .original:
            guard isMovieInput(result.input) else { throw ScanFailure.unsupported }
            media = result.input
        case .filtered:
            guard result.summary.video != nil, let output = result.output,
                  result.summary.decision == "Clear" || result.summary.decision == "Masked" else {
                throw FilterError.message("A completed filtered movie is required.")
            }
            media = output
        }
        guard media.isFileURL else { throw ScanFailure.unsupported }
        let folder = result.log.deletingLastPathComponent()
        let cache = folder.appendingPathComponent("playback-" + version.rawValue + ".mov")
        func asset(_ url: URL) -> AVURLAsset {
            AVURLAsset(url: url, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: cache.path) { return PlaybackSource(asset: asset(cache), converted: true) }
        let candidate = asset(media)
        if !convert, (try? await directlyPlayable(candidate)) == true {
            return PlaybackSource(asset: candidate, converted: false)
        }
        try Task.checkCancellation()
        let stage = folder.appendingPathComponent("playback-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        let native = try await ExtraMedia.decode(media, folder: stage, video: true)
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

    func start(_ result: ResultFile, version: MovieVersion = .filtered, convert: Bool = false) {
        stop()
        let id = session
        preparing = true
        pending = Task {
            do {
                let source = try await PlaybackSource.prepare(result, version: version, convert: convert)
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
                            self.playbackFailed(result, version: version, source: source, error: item.error)
                        }
                    }
                }
                failed = NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] note in
                    let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                    Task { @MainActor in
                        guard let self, self.session == id else { return }
                        self.playbackFailed(result, version: version, source: source, error: error)
                    }
                }
                end = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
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

    private func playbackFailed(_ result: ResultFile, version: MovieVersion, source: PlaybackSource, error: Error?) {
        if !source.converted {
            start(result, version: version, convert: true)
        } else {
            stop()
            issue = error?.localizedDescription ?? "Unable to play this movie."
        }
    }
}

struct NativeMovieView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player = nil
    }
}

struct InlineMovie<Poster: View>: View {
    let result: ResultFile
    var version: MovieVersion = .filtered
    @ViewBuilder let poster: () -> Poster
    @StateObject private var playback = InlinePlayback()
    @Environment(\.controlActiveState) private var windowState

    var body: some View {
        ZStack {
            if let player = playback.player {
                NativeMovieView(player: player)
                    .accessibilityLabel(version == .original ? "Original video" : "Filtered video")
            } else {
                poster()
                if let issue = playback.issue {
                    VStack {
                        Text(issue).font(.callout).multilineTextAlignment(.center)
                        Button("Retry playback") { playback.start(result, version: version) }
                    }.padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                } else if !playback.preparing {
                    InlinePlayButton(label: "Play " + version.rawValue + " video", identifier: version == .original ? "playOriginalMovie" : "playFilteredMovie") { playback.start(result, version: version) }
                }
            }
            if playback.preparing {
                ProgressView("Preparing playback").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .onAppear { if version == .original { playback.start(result, version: version) } }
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
