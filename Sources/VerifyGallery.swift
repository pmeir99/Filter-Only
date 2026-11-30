import AppKit

extension Workbench {
    /// Exercise the same actions as the gallery, inspector and movie comparison.
    /// All media captured here are bundled test fixtures.
    func verifyGalleryAndProgress(window: NSWindow, directory: URL) async throws {
        func checkpoint(_ stage: String) throws {
            try stage.write(to: directory.appendingPathComponent("window-checkpoint.txt"), atomically: true, encoding: .utf8)
        }
        func check(_ condition: Bool, _ reason: String) throws {
            if !condition { throw FilterError.message(reason) }
        }
        @MainActor func waitForRun(_ observe: @MainActor () throws -> Void = {}) async throws {
            let deadline = ProcessInfo.processInfo.systemUptime + 180
            while busy {
                try observe()
                try check(ProcessInfo.processInfo.systemUptime < deadline, "Workbench batch timed out")
                try await Task.sleep(nanoseconds: 10_000_000)
            }
        }
        @MainActor func screenshot(_ name: String) throws {
            guard let view = window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw ScanFailure.unsupported }
            view.displayIfNeeded()
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let data = rep.representation(using: .png, properties: [:]) else { throw ScanFailure.unsupported }
            try data.write(to: directory.appendingPathComponent(name + ".png"))
        }
        try checkpoint("opening duplicate imported photos")
        guard let portrait = try Sample.all().first(where: { $0.file == "portrait.jpg" }) else { throw ScanFailure.unsupported }
        run([(portrait.url, nil), (portrait.url, nil)])
        try check(selected == galleryID && Set(gallery.map(\.id)).count == 2,
                  "Repeated filenames lost their separate gallery slots")
        try await waitForRun()
        for item in gallery {
            guard case let .finished(result, nil) = item.status,
                  let before = result.originalPreview, let after = result.preview,
                  let original = NSImage(contentsOf: before), let filtered = NSImage(contentsOf: after),
                  original.size == filtered.size, original.size.width > 0,
                  try Data(contentsOf: before) != Data(contentsOf: after) else {
                throw FilterError.message("Imported masked photo has a visible tile or an invalid comparison")
            }
        }
        try checkpoint("opening the gallery")
        let files = try Sample.all().map(\.file)
        samples()
        try check(selected == galleryID && gallery.map(\.file) == files, "The sample command did not immediately open the entire gallery")
        task?.cancel()
        await task?.value
        try check(!busy && gallery.allSatisfy { if case .cancelled = $0.status { return true }; return false },
                  "Cancelled gallery kept queued jobs")

        try checkpoint("filtering the gallery")
        samples()
        var lastCount = -1
        var peak = 0, inspectedSelection: UUID?, galleryVideoAdvanced = false
        try await waitForRun {
            if galleryFinished != lastCount {
                lastCount = galleryFinished
                try checkpoint("gallery \(lastCount) of \(files.count)")
            }
            var active = 0
            for item in gallery {
                if case let .filtering(tracker) = item.status {
                    active += 1
                    if let p = tracker?.snapshot, p.stage == .filtering,
                       let f = p.fraction, f > 0 && f < 1 { galleryVideoAdvanced = true }
                }
            }
            peak = max(active, peak)
            if inspectedSelection == nil, let ready = gallery.compactMap(\.result).first, galleryFinished < files.count {
                inspectedSelection = ready.id
                selected = ready.id
            }
        }
        try check((2...4).contains(peak) && galleryVideoAdvanced, "Gallery did not run concurrently with live movie progress")
        try check(inspectedSelection != nil && selected == inspectedSelection, "A background result stole the selection")
        try check(gallery.map(\.file) == files && galleryFinished == files.count, "Gallery order or count changed")
        for item in gallery {
            guard case let .finished(r, image?) = item.status, image.width > 0, image.height > 0,
                  r.preview != nil, r.output != nil, r.summary.file == item.file,
                  r.summary.decision == r.summary.expected, (r.summary.mismatchedFrames ?? []).isEmpty else {
                if let r = item.result {
                    try r.exportReport(to: directory.appendingPathComponent("gallery-" + item.file + ".json"))
                    let mismatches = r.summary.mismatchedFrames ?? []
                    throw FilterError.message("Gallery " + item.file + " · " + r.summary.decision + " · " +
                                              r.summary.reason + " · mismatched frames " + String(describing: mismatches))
                }
                throw FilterError.message("Missing finished gallery result for " + item.file)
            }
        }
        selected = galleryID
        try await Task.sleep(nanoseconds: 350_000_000)
        try checkpoint("capturing the sample gallery")
        try screenshot("sample-gallery")
        guard let motion = gallery.first(where: { $0.file == "motion-60.mp4" })?.result else { throw ScanFailure.unsupported }
        selected = motion.id
        try checkpoint("comparing full and fast movie progress")
        compareVideo(motion)
        var trackers = [MovieProgress](), partial = Set<Int>(), last = [Int: Double](), captured = false
        try await waitForRun {
            guard let tracker = activeMovie else { return }
            if !trackers.contains(where: { $0 === tracker }) { trackers.append(tracker) }
            let pass = trackers.count - 1, state = tracker.snapshot
            guard state.stage == .filtering, let fraction = state.fraction else { return }
            try check(fraction >= (last[pass] ?? 0) && fraction <= 1, "Movie scan progress went backward or exceeded 100%")
            last[pass] = fraction
            if fraction > 0 && fraction < 1 && state.inspected > 0 { partial.insert(pass) }
            if !captured && fraction >= 0.25 && fraction < 0.85 {
                try checkpoint("capturing movie progress")
                try screenshot("movie-progress")
                captured = true
            }
        }
        try check(activeMovie == nil && trackers.count == 2 && partial.count == 2 && captured, "Missing full-rate or fast progress")
        let full = trackers[0].snapshot, fast = trackers[1].snapshot
        try check(full.stage == .complete && full.inspected == 24 && full.dropped == 0 &&
                  fast.stage == .complete && fast.inspected == 12 && fast.dropped == 12,
                  "Finished progress counts differ from the actual output")
        try checkpoint("cancelling an open movie")
        let resultCount = results.count
        run([(motion.input, nil)])
        var cancelledDuringMovie = false
        try await waitForRun {
            if !cancelledDuringMovie, let s = activeMovie?.snapshot, s.stage == .filtering, s.inspected > 0 {
                cancelledDuringMovie = true
                task?.cancel()
            }
        }
        try check(cancelledDuringMovie && results.count == resultCount && activeMovie == nil,
                  "Cancelling an open movie left a partial result or progress bar")

        let missing = Sample(name: "Missing control", file: "missing-control.png", people: false, skin: false,
                             note: "", expectedFrames: nil)
        guard let clear = try Sample.all().first(where: { $0.file == "rocket.bmp" }) else { throw ScanFailure.unsupported }
        try checkpoint("isolating a missing sample")
        runGallery([missing, clear], warmup: nil)
        try await waitForRun()
        try check(gallery.first?.result?.summary.decision == "Failed" && gallery.first?.result?.preview == nil &&
                  gallery.last?.result?.summary.decision == "Clear", "A failed sample prevented a sibling from finishing")
        let evidence = ["preloadedFilteredThumbnails": files.count, "maxConcurrentSamples": peak,
                        "moviePassesWithIntermediateProgress": partial.count, "fullFrames": full.inspected,
                        "fastFrames": fast.inspected, "fastDropped": fast.dropped]
        try checkpoint("complete")
        try pretty(evidence).write(to: directory.appendingPathComponent("gallery.json"), atomically: true, encoding: .utf8)
    }
}
