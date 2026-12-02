import AppKit
import AVKit
import SwiftUI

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
        try checkpoint("measuring native open panel and checking warm-up")
        open()
        guard let panel = openPanel else { throw FilterError.message("File picker did not open.") }
        // Let an already submitted Core ML request finish. No more warm-up
        // requests may start while browsing, and cancelling must never import.
        await warmup?.value
        let beforeCount = results.count
        try await Task.sleep(nanoseconds: 400_000_000)
        let panelServices = PanelCPUReading()
        let wall = clockMS(), cpu = clock()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let panelCPU = 100 * Double(clock() - cpu) / Double(CLOCKS_PER_SEC) / ((clockMS() - wall) / 1000)
        try check(warmup == nil && !busy && results.count == beforeCount, "Filtering ran while browsing the picker")
        let openServices = panelServices.changes()
        panel.cancel(nil)
        for _ in 0..<100 where openPanel != nil { try await Task.sleep(nanoseconds: 20_000_000) }
        try check(openPanel == nil && !busy && results.count == beforeCount, "Cancelling the picker started an import")
        while let step = warmup { await step.value }
        try check(warmFailures.isEmpty, "Warm-up failures: " + warmFailures.joined(separator: ", "))
        let idleWall = clockMS(), idleCPU = clock()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let idlePercent = 100 * Double(clock() - idleCPU) / Double(CLOCKS_PER_SEC) / ((clockMS() - idleWall) / 1000)
        let savePanel = NSSavePanel()
        FilePanels.present(savePanel) { _ in }
        try await Task.sleep(nanoseconds:400_000_000)
        let saveServices = PanelCPUReading()
        let saveStart = clockMS(), saveCPU = clock()
        try await Task.sleep(nanoseconds:1_500_000_000)
        let savePercent = 100000*Double(clock()-saveCPU)/Double(CLOCKS_PER_SEC)/(clockMS()-saveStart)
        let saveMeasurements = saveServices.changes()
        savePanel.cancel(nil)
        try pretty(["idle":["app":idlePercent],"open":openServices.merging(["app":panelCPU]) { _,new in new },"save":saveMeasurements.merging(["app":savePercent]) { _,new in new }]).write(to:directory.appendingPathComponent("panel-cpu.json"),atomically:true,encoding:.utf8)
        try checkpoint("checking clipboard imports and wall-time accounting")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        guard let pasteSample = try Sample.all().first(where: { $0.file == "portrait.jpg" }) else { throw ScanFailure.unsupported }
        board.setData(try Data(contentsOf: pasteSample.url), forType: NSPasteboard.PasteboardType("public.jpeg"))
        try check(pasteImages(from: board), "Image clipboard was rejected")
        try await waitForRun()
        guard let pasted = current, pasted.summary.decision == "Masked", let parts = pasted.summary.wallBreakdown else {
            throw FilterError.message("Pasted image did not complete its scan")
        }
        try check(pasted.summary.reason.contains("Automatic ·") && parts.contains { $0.stage == "Choose photo route" }, "Missing live photo routing evidence")
        try check(abs(parts.reduce(0) { $0 + $1.ms } - pasted.summary.totalMS) < 0.01, "Timing breakdown does not add to file total")
        try checkpoint("opening duplicate imported photos")
        guard let portrait = try Sample.all().first(where: { $0.file == "portrait.jpg" }) else { throw ScanFailure.unsupported }
        run([(portrait.url, nil), (portrait.url, nil)])
        try check(selected == galleryID && Set(gallery.map(\.id)).count == 2,
                  "Repeated filenames lost their separate gallery slots")
        try await waitForRun()
        for item in gallery {
            guard case let .finished(result, tile?) = item.status, tile.width > 0,
                  result.summary.reason.contains("Automatic ·"),
                  let before = result.originalPreview, let after = result.preview,
                  let original = NSImage(contentsOf: before), let filtered = NSImage(contentsOf: after),
                  original.size == filtered.size, original.size.width > 0,
                  try Data(contentsOf: before) != Data(contentsOf: after) else {
                throw FilterError.message("Imported masked photo lacks its filtered tile or a valid comparison")
            }
        }
        try checkpoint("checking photo navigation and momentary original")
        guard let first = gallery.first?.result, let lastPhoto = gallery.last?.result else { throw ScanFailure.unsupported }
        selected = first.id
        try check(adjacentGalleryResult(-1) == nil && adjacentGalleryResult(1) == lastPhoto.id, "Gallery arrow order changed")
        window.makeKeyAndOrderFront(nil)
        func holdButton(_ view: NSView) -> HoldOriginalButton? {
            if let button = view as? HoldOriginalButton { return button }
            for child in view.subviews { if let button = holdButton(child) { return button } }
            return nil
        }
        var hold: HoldOriginalButton?
        for _ in 0..<60 {
            if let content = window.contentView { hold = holdButton(content) }
            if hold != nil && window.isKeyWindow { break }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        guard let hold,
              let down = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                   context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
              let up = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: -30, y: -30), modifierFlags: [],
                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                   context: nil, eventNumber: 1, clickCount: 1, pressure: 0) else {
            throw FilterError.message("Missing real hold-to-reveal control in the photo canvas")
        }
        func pressInKeyWindow() {
            if window.isKeyWindow { hold.mouseDown(with: down) }
            else { hold.beginMouseHold(inKeyWindow: true) }
        }
        hold.beginMouseHold(inKeyWindow: false)
        try check(!hold.showingOriginal, "Inactive window accepted an original reveal")
        pressInKeyWindow()
        try check(hold.showingOriginal, "Press did not reveal the original")
        hold.mouseUp(with: up)
        try check(!hold.showingOriginal, "Release outside the button left the original visible")
        pressInKeyWindow()
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        try check(!hold.showingOriginal, "Inactive window left the original visible")
        pressInKeyWindow()
        stepGallery(1)
        try await Task.sleep(nanoseconds: 350_000_000)
        try check(selected == lastPhoto.id && !hold.showingOriginal && adjacentGalleryResult(1) == nil,
                  "Navigation carried the revealed original to another item")
        stepGallery(-1)
        try check(selected == first.id, "Reverse navigation lost the first photo")

        let pane = NSHostingController(rootView: Preferences(model: self))
        let settingsWindow = NSWindow(contentViewController: pane)
        settingsWindow.isReleasedWhenClosed = false
        settingsWindow.makeKeyAndOrderFront(nil)
        try await Task.sleep(nanoseconds: 300_000_000)
        let settingsView = pane.view
        settingsView.displayIfNeeded()
        if let bitmap = settingsView.bitmapImageRepForCachingDisplay(in: settingsView.bounds) {
            settingsView.cacheDisplay(in: settingsView.bounds, to: bitmap)
            if let data = bitmap.representation(using: .png, properties: [:]) {
                try data.write(to: directory.appendingPathComponent("settings-tabs.png"))
            }
        }
        settingsWindow.close()
        window.makeKeyAndOrderFront(nil)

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
            guard case let .finished(r, image) = item.status, let sample = item.sample,
                  (image != nil) == sample.allowsGalleryPreview(r), (image?.width ?? 1) > 0,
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
        try checkpoint("mounting the native movie player")
        let player = AVPlayer(playerItem: AVPlayerItem(asset: try await PlaybackSource.prepare(motion).asset))
        let playerHost = NSHostingController(rootView: NativeMovieView(player: player))
        let playerWindow = NSWindow(contentViewController: playerHost)
        playerWindow.isReleasedWhenClosed = false
        playerWindow.setContentSize(NSSize(width: 420, height: 260))
        playerWindow.orderFront(nil)
        func containsPlayer(_ view: NSView) -> Bool {
            if let native = view as? AVPlayerView { return native.player === player }
            return view.subviews.contains(where: containsPlayer)
        }
        for _ in 0..<60 {
            playerHost.view.displayIfNeeded()
            if containsPlayer(playerHost.view) { break }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        try check(containsPlayer(playerHost.view), "Movie controls failed to mount in a SwiftUI window")
        playerWindow.close()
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

        try checkpoint("comparing independent workflows on one portrait")
        let defaults = settings
        let comparison = WorkflowComparison()
        let one = comparison.newDraft(settings: defaults)
        comparison.update(one)
        var two = comparison.newDraft(settings: defaults)
        two.settings.workflowModel = .people(.detail)
        two.settings.shape = .extended
        comparison.update(two)
        comparison.run(source: first, model: self)
        try await waitForRun()
        let runs = comparison.workflows.compactMap(\.result)
        try check(runs.count == 2 && runs.allSatisfy { $0.summary.file == first.summary.file && $0.output != nil }
                  && runs.map(\.summary.settings) == [one.settings, two.settings] && settings == defaults,
                  "Workflow settings or results leaked between runs")
        try check(runs.allSatisfy { result in
            result.summary.totalMS >= (result.firstFrame?.ms ?? 0) && result.output != nil &&
            !result.summary.models.keys.contains(where: { $0.hasPrefix("Load ") })
        }, "A warmed detector reloaded or its file timer missed processing")
        let cardHost = NSHostingController(rootView: ComparisonWorkspace(source: first, model: self, comparison: comparison, close: {}))
        let cardWindow = NSWindow(contentViewController: cardHost)
        cardWindow.isReleasedWhenClosed = false
        cardWindow.setContentSize(NSSize(width: 1024, height: 620))
        cardWindow.orderFront(nil)
        try await Task.sleep(nanoseconds: 350_000_000)
        defer { cardWindow.close() }
        let cardView = cardHost.view
        cardView.displayIfNeeded()
        guard let cardBitmap = cardView.bitmapImageRepForCachingDisplay(in: cardView.bounds) else { throw ScanFailure.unsupported }
        cardView.cacheDisplay(in: cardView.bounds, to: cardBitmap)
        try cardBitmap.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("workflow-cards.png"))
        two.settings = defaults
        comparison.update(two)
        try check(comparison.workflows[0].result != nil && comparison.workflows[1].result == nil,
                  "Edited workflow still displayed stale measurements")
        let missing = Sample(name: "Missing control", file: "missing-control.png", people: false, skin: false,
                             note: "", expectedFrames: nil)
        guard let clear = try Sample.all().first(where: { $0.file == "rocket.bmp" }) else { throw ScanFailure.unsupported }
        try checkpoint("isolating a missing sample")
        runGallery([missing, clear], warmup: nil)
        try await waitForRun()
        try check(gallery.first?.result?.summary.decision == "Failed" && gallery.first?.result?.preview == nil &&
                  gallery.last?.result?.summary.decision == "Clear", "A failed sample prevented a sibling from finishing")
        let evidence = ["holdToRevealChecks": 3, "navigationChecks": 3, "preloadedFilteredThumbnails": files.count, "maxConcurrentSamples": peak,
                        "moviePassesWithIntermediateProgress": partial.count, "fullFrames": full.inspected,
                        "fastFrames": fast.inspected, "fastDropped": fast.dropped]
        try checkpoint("complete")
        try pretty(evidence).write(to: directory.appendingPathComponent("gallery.json"), atomically: true, encoding: .utf8)
    }
}
