import AVFoundation
import Foundation

@MainActor
func verifyInlinePlayback(_ samples: [Sample], policy: Policy, directory: URL) async throws {
    guard let mixed = samples.first(where: { $0.file == "with-audio.mp4" }) else { throw ScanFailure.unsupported }
    let native = try await pipeline(mixed.url, settings: Settings(), policy: policy)
    guard native.summary.decision == "Masked", let output = native.output else { throw FilterError.message("Missing masked movie for playback.") }
    let immediate = try await PlaybackSource.prepare(native)
    guard !immediate.converted && immediate.asset.url == output && immediate.asset.url != native.input else {
        throw FilterError.message("Inline playback selected a different file from the filtered MOV.")
    }
    // Exercise AVPlayer's actual presentation clock and the controller's teardown.
    func play(_ result: ResultFile) async throws {
        let state = InlinePlayback()
        defer { state.stop() }
        state.start(result)
        let deadline = ProcessInfo.processInfo.systemUptime + 20
        while ProcessInfo.processInfo.systemUptime < deadline {
            if let issue = state.issue { throw FilterError.message("Inline playback: " + issue) }
            if let player = state.player, player.currentItem?.status == .readyToPlay, player.currentTime().seconds > 0.015 {
                state.stop()
                guard state.player == nil && player.currentItem == nil && player.rate == 0 else {
                    throw FilterError.message("Changing movie left the old player attached.")
                }
                return
            }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        throw FilterError.message("Inline movie clock did not advance.")
    }
    try await play(native)
    let fixture = mixed.url.deletingLastPathComponent().appendingPathComponent("timing/clear-audio.webm")
    let clear = try await pipeline(fixture, settings: Settings(), policy: policy)
    guard clear.summary.decision == "Clear", clear.output == clear.input else { throw FilterError.message("Expected a clear WebM for local playback.") }
    let prepared = try await PlaybackSource.prepare(clear, convert: true)
    let reused = try await PlaybackSource.prepare(clear)
    guard prepared.converted && reused.asset.url == prepared.asset.url, try await prepared.asset.load(.isPlayable),
          let track = try await prepared.asset.loadTracks(withMediaType: .video).first,
          try await prepared.asset.loadTracks(withMediaType: .audio).count == 1 else {
        throw FilterError.message("Local video playback conversion lost video or audio.")
    }
    let duration = try await track.load(.timeRange).duration.seconds
    guard abs(duration - 0.5) < 0.01 else { throw FilterError.message("Playback conversion changed the video duration.") }
    try await play(clear)
    let cancelled = InlinePlayback()
    cancelled.start(clear)
    cancelled.stop()
    try await Task.sleep(nanoseconds: 100_000_000)
    guard cancelled.player == nil && !cancelled.preparing && cancelled.issue == nil else {
        throw FilterError.message("A dismissed result restarted video playback.")
    }
    try pretty(["playsFilteredOutput": true, "nativeClockAdvanced": true, "fallbackClockAdvanced": true,
                "fallbackHasAudio": true, "cancelledPreparation": true, "reusedLocalMovie": true])
        .write(to: directory.appendingPathComponent("inline-playback.json"), atomically: true, encoding: .utf8)
}
