import AVFoundation
import CoreImage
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
    func play(_ result: ResultFile, version: MovieVersion = .filtered) async throws {
        let state = InlinePlayback()
        defer { state.stop() }
        state.start(result, version: version)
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
    guard let study = samples.first(where: { $0.file == "study-cuts.mp4" }) else { throw ScanFailure.unsupported }
    let protected = try await pipeline(study.url, settings: Settings(), policy: policy)
    let original = try await PlaybackSource.prepare(protected, version: .original)
    guard (protected.summary.fullyBlockedFrames ?? 0) > 0, original.asset.url == protected.input,
          protected.output != protected.input else {
        throw FilterError.message("A blocked movie did not keep its original and filtered sources independent.")
    }
    try await play(protected, version: .original)
    let convertedOriginal = try await PlaybackSource.prepare(protected, version: .original, convert: true)
    let convertedFiltered = try await PlaybackSource.prepare(protected, convert: true)
    guard convertedOriginal.asset.url != convertedFiltered.asset.url,
          (try await PlaybackSource.prepare(protected)).asset.url == convertedFiltered.asset.url else {
        throw FilterError.message("Original playback contaminated the filtered playback cache.")
    }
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
    try await verifyAnimationPlayback(samples, policy: policy, fixtureDirectory: fixture.deletingLastPathComponent())
    try pretty(["animationFramesAndDelays": true, "finiteAndInfiniteAnimations": true, "animationPauseAndTeardown": true,
                "fullyMaskedAnimationPixels": true, "playsFilteredOutput": true, "nativeClockAdvanced": true, "fallbackClockAdvanced": true,
                "fallbackHasAudio": true, "cancelledPreparation": true, "reusedLocalMovie": true])
        .write(to: directory.appendingPathComponent("inline-playback.json"), atomically: true, encoding: .utf8)
}

@MainActor
private func verifyAnimationPlayback(_ samples: [Sample], policy: Policy, fixtureDirectory: URL) async throws {
    func waitFor(_ state: AnimationPlayback, _ description: String, until condition: () -> Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 8
        while !condition() {
            if let issue = state.issue { throw FilterError.message(description + " — " + issue) }
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw FilterError.message(description) }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        if let issue = state.issue { throw FilterError.message(description + " — " + issue) }
    }

    for (suffix, passes) in [("gif", 2), ("webp", 0), ("apng", 2)] {
        let url = fixtureDirectory.appendingPathComponent("clear-animation." + suffix)
        let result = try await pipeline(url, settings: Settings(), policy: policy)
        guard result.summary.decision == "Clear", result.input == result.output else {
            throw FilterError.message("Expected a clear two-frame animation: " + suffix)
        }
        let stream = try await AnimationReader.open(result, edge: 64)
        guard stream.count == 2, stream.passes == passes else {
            throw FilterError.message("Incorrect frame or play count for \(suffix): decoded \(stream.count) frames, \(stream.passes) plays; expected 2 frames, \(passes) plays.")
        }
        let first = try await stream.frame(0), second = try await stream.frame(1)
        guard first.image.width == 64, second.image.height == 64,
              abs(first.delay - 0.14) < 0.007, abs(second.delay - 0.26) < 0.007 else {
            throw FilterError.message("Incorrect preview for \(suffix): \(first.image.width)×\(first.image.height) and \(second.image.width)×\(second.image.height); delays \(first.delay), \(second.delay). Expected 64×64 and delays 0.14, 0.26 s.")
        }
        let state = AnimationPlayback()
        defer { state.reset() }
        state.play(result, edge: 64)
        try await waitFor(state, "No decoded first frame for " + suffix) { state.image != nil }
        state.pause()
        let paused = state.image, index = state.index
        try await Task.sleep(nanoseconds: 310_000_000)
        guard !state.playing, state.index == index, state.image === paused else {
            throw FilterError.message("Animation advanced while paused.")
        }
        state.play(result, edge: 64)
        if passes == 0 {
            for target in [1, 0, 1, 0] {
                try await waitFor(state, "Infinite animation failed to cycle.") { state.index == target }
            }
            guard state.playing else { throw FilterError.message("Infinite animation stopped.") }
        } else {
            try await waitFor(state, "Finite animation failed to finish.") { !state.playing }
            guard state.pass == passes, state.index == 1, state.image != nil else {
                throw FilterError.message("Finite animation stopped on the wrong frame or play.")
            }
        }
        state.reset()
        state.play(result, edge: 64)
        state.reset()
        try await Task.sleep(nanoseconds: 30_000_000)
        guard state.image == nil, !state.playing, state.issue == nil else {
            throw FilterError.message("Dismissed animation displayed a stale frame.")
        }
    }

    guard let sample = samples.first(where: { $0.file == "study-loop.gif" }) else { throw ScanFailure.unsupported }
    let masked = try await pipeline(sample.url, settings: Settings(), policy: policy)
    guard masked.summary.decision == "Masked", masked.output != masked.input else {
        throw FilterError.message("No masked animation available to verify playback.")
    }
    let stream = try await AnimationReader.open(masked, edge: 128)
    let blocked = try await stream.frame(1)
    let pixels = verificationPixels(CIImage(cgImage: blocked.image), topRect: CGRect(x: 0, y: 0, width: 1, height: 1))
    guard !pixels.isEmpty, abs(blocked.delay - 0.4) < 0.007, stream.passes == 0,
          stride(from: 0, to: pixels.count, by: 4).allSatisfy({ i in
              pixels[i] == 0 && pixels[i + 1] == 0 && pixels[i + 2] == 0 && pixels[i + 3] == 255
          }) else { throw FilterError.message("The displayed protected frame lost its coverage or timing.") }
}
