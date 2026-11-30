import AVFoundation
import CoreImage
import ImageIO

private func checkVideo(_ condition: Bool, _ message: String) throws {
    if !condition { throw FilterError.message(message) }
}

private func verifyCadenceAndSettings() throws {
    // Every tick has exactly one visible source. Use a nonzero start and a
    // fractional input clock to expose drift and accidental integer division.
    let origin = CMTime(value: 7, timescale: 10)
    for (numerator, denominator) in [(48, 1), (50, 1), (60, 1), (90, 1), (120, 1), (60000, 1001)] {
        var kept = [CMTime]()
        for index in 0..<3000 {
            func time(_ i: Int) -> CMTime {
                origin + CMTime(value: Int64(i * denominator), timescale: Int32(numerator))
            }
            if let t = videoTick(start: time(index), end: time(index + 1), origin: origin) {
                try checkVideo(t >= time(index) && t < time(index + 1), "Selected a frame outside its presentation interval")
                kept.append(t)
            }
        }
        let count = (3000 * denominator * 30 + numerator - 1) / numerator
        try checkVideo(kept.count == count, "Wrong output count for rate \(numerator)/\(denominator)")
        for (i, t) in kept.enumerated() {
            try checkVideo(t == origin + CMTime(value: Int64(i), timescale: 30), "30 fps tick drift")
        }
    }
    var probe = VideoRateProbe()
    for i in 0..<1200 {
        let roundedMS = (Double(i) * 1000 / 30).rounded()
        try checkVideo(try !probe.exceeds30(at: CMTime(value: Int64(roundedMS), timescale: 1000)), "Rounded 30 fps was capped")
    }
    var legacy = Settings()
    legacy.profile = .detail
    legacy.style = .pixelate
    legacy.margin = 0.12
    var fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as! [String: Any]
    fields.removeValue(forKey: "fastVideoFiltration")
    fields.removeValue(forKey: "nsfwBlock")
    fields.removeValue(forKey: "includeIsolatedSkin")
    let data = try JSONSerialization.data(withJSONObject: fields)
    let restored = try JSONDecoder().decode(Settings.self, from: data)
    try checkVideo(legacy == restored, "Upgrading lost filter settings")
    legacy.fastVideoFiltration = true
    let roundTrip = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(legacy))
    try checkVideo(roundTrip == legacy, "Fast video setting did not persist")
    var covered = legacy
    covered.nsfwBlock = false
    covered.profile = .extraLarge
    covered.target = .people
    covered.skinOnly = true
    var saved = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(covered))
    try checkVideo(saved.skinOnly && !saved.nsfwBlock && saved.profile == .extraLarge,
                   "The selected coverage, classifier or model changed after relaunch")
    saved.skinOnly = false
    try checkVideo(saved.target == .people, "Changing coverage lost the separate isolated-skin preference")
}

private func thumbnailRGB(_ image: CIImage) -> [UInt8] {
    let size = 32
    let scaled = image.transformed(by: CGAffineTransform(scaleX: CGFloat(size) / image.extent.width,
                                                         y: CGFloat(size) / image.extent.height))
    var values = [UInt8](repeating: 0, count: size * size * 4)
    values.withUnsafeMutableBytes { bytes in
        context.render(scaled, toBitmap: bytes.baseAddress!, rowBytes: size * 4,
                       bounds: CGRect(x: 0, y: 0, width: size, height: size), format: .RGBA8, colorSpace: rgb)
    }
    return values
}

private func confirmVisiblePaint(_ rgb: [UInt8], expected: String, name: String) throws {
    var magenta = 0
    for i in stride(from: 0, to: rgb.count, by: 4) {
        if rgb[i] > 165 && rgb[i + 1] < 95 && rgb[i + 2] > 165 { magenta += 1 }
    }
    try checkVideo((magenta >= 5) == (expected == "Masked"), "Visible mask differs from trace for " + name)
}

private func inspectMovieOutput(_ result: ResultFile, sample: Sample, sourceLabels: [String],
                                times: [CMTime], videoDuration: Double, audioDuration: Double?,
                                clearReference: [UInt8]?) async throws {
    guard let output = result.output, output.pathExtension == "mov" else {
        throw FilterError.message("Expected a filtered MOV for " + sample.file + " · " + result.summary.reason)
    }
    let asset = AVURLAsset(url: output, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ScanFailure.unsupported }
    let range = try await track.load(.timeRange)
    try checkVideo(abs(range.end.seconds - videoDuration) < 0.002, "Video end changed for \(sample.file): \(range.end.seconds)")
    let audio = try await asset.loadTracks(withMediaType: .audio)
    try checkVideo(audio.count == (audioDuration == nil ? 0 : 1), "Audio track count changed for " + sample.file)
    if let expected = audioDuration, let track = audio.first {
        let r = try await track.load(.timeRange)
        try checkVideo(abs(r.start.seconds) < 0.002 && abs(r.end.seconds - expected) < 0.003,
                       "Audio timing changed for \(sample.file): \(r.start.seconds)–\(r.end.seconds)")
    }

    let reader = try MovieReader(asset, track)
    defer { reader.reader.cancelReading() }
    var count = 0
    while let buffer = try reader.next() {
        guard count < times.count, let pixels = CMSampleBufferGetImageBuffer(buffer) else {
            throw FilterError.message("Unexpected output frame in " + sample.file)
        }
        let timestamp = CMSampleBufferGetPresentationTimeStamp(buffer)
        let trace = try result.frame(at: count + 1)
        guard let source = trace.sourceFrame, sourceLabels.indices.contains(source - 1),
              let written = trace.outputTimestampSeconds else { throw ScanFailure.unsupported }
        let label = sourceLabels[source - 1]
        try checkVideo(abs(timestamp.seconds - times[count].seconds) < 0.0002 &&
                       abs(timestamp.seconds - written) < 0.0002, "Output PTS differs from the frame plan for " + sample.file)
        try checkVideo(trace.expected == label && trace.decision == label, "Wrong inspected frame label for " + sample.file)
        let rgb = thumbnailRGB(CIImage(cvPixelBuffer: pixels))
        try confirmVisiblePaint(rgb, expected: label, name: sample.file)
        if let reference = clearReference {
            var difference = 0
            for i in stride(from: 0, to: rgb.count, by: 4) {
                for c in 0..<3 { difference += abs(Int(rgb[i + c]) - Int(reference[i + c])) }
            }
            let meanError = Double(difference) / (32 * 32 * 3)
            try checkVideo(meanError < 15, "Clear output differs from the rocket control at frame \(count + 1), RGB mean error \(meanError)")
        }
        count += 1
    }
    try checkVideo(count == times.count, "Exported frame count changed for " + sample.file)
}

private func verifyWebSamples(_ samples: [Sample], policy: Policy, directory: URL) async throws {
    var settings = Settings()
    settings.color = "ff00ff"
    var results = [Summary]()
    for sample in samples where sample.file.hasPrefix("web-") {
        guard let labels = sample.expectedFrames else { throw FilterError.message("Missing web control labels for " + sample.file) }
        let result = try await pipeline(sample.url, settings: settings, policy: policy, expected: sample.expected(settings.target))
        try result.exportReport(to: directory.appendingPathComponent(sample.file + "-pixels.json"))
        try checkVideo(result.summary.decision == sample.expected(settings.target) && result.summary.frames == labels.count &&
                       result.summary.mismatchedFrames == [], "Web media scan failed for " + sample.file + " · " + result.summary.reason)
        results.append(result.summary)
        switch sample.file {
        case "web-flower.mp4":
            guard let output = result.output,
                  try Data(contentsOf: output) == Data(contentsOf: sample.url) else {
                throw FilterError.message("The clear filmed clip was re-encoded or lost its audio.")
            }
            let asset = AVURLAsset(url: output)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            try checkVideo(audio.count == 1, "The filmed clip has no audio track.")
        case "web-inline.gif", "web-loop.webp":
            let gif = sample.file.hasSuffix(".gif")
            let delays = gif ? [0.2, 0.4, 0.2] : [0.15, 0.44, 0.22]
            guard let output = result.output, output.pathExtension == "apng",
                  let src = CGImageSourceCreateWithURL(output as CFURL, nil),
                  CGImageSourceGetCount(src) == labels.count, delays.count == labels.count else {
                throw FilterError.message("Missing animation frames for " + sample.file)
            }
            let info = CGImageSourceCopyProperties(src, nil) as? [String: Any]
            let png = info?[kCGImagePropertyPNGDictionary as String] as? [String: Any]
            let loops = png?[kCGImagePropertyAPNGLoopCount as String] as? Int
            try checkVideo(loops == (gif ? 0 : 2), "Animation loop count changed for " + sample.file)
            for i in labels.indices {
                guard let image = CGImageSourceCreateImageAtIndex(src, i, nil),
                      let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [String: Any],
                      let timing = props[kCGImagePropertyPNGDictionary as String] as? [String: Any],
                      let delay = timing[kCGImagePropertyAPNGDelayTime as String] as? Double else {
                    throw FilterError.message("Unreadable animation frame for " + sample.file)
                }
                try checkVideo(abs(delay - delays[i]) < 0.003, "Animation delay changed for " + sample.file)
                try confirmVisiblePaint(thumbnailRGB(CIImage(cgImage: image)), expected: labels[i], name: sample.file)
            }
        default:
            let times = labels.indices.map { CMTime(value: Int64($0), timescale: 4) }
            try await inspectMovieOutput(result, sample: sample, sourceLabels: labels, times: times,
                                         videoDuration: Double(labels.count) / 4, audioDuration: nil, clearReference: nil)
        }
    }
    try pretty(results).write(to: directory.appendingPathComponent("web-media.json"), atomically: true, encoding: .utf8)
}

func verifyVideos(_ samples: [Sample], policy: Policy, into directory: URL) async throws {
    try verifyCadenceAndSettings()
    try await verifyWebSamples(samples, policy: policy, directory: directory)
    let root = Bundle.main.resourceURL!.appendingPathComponent("Samples")
    // Compare moving pictures with an independently encoded all-rocket clip.
    // Both references then use the movie decoder's video color range and the
    // same 256 px framing as the WebM, including the fixture's resize kernel.
    let control = AVURLAsset(url: root.appendingPathComponent("timing/clear-30.mp4"))
    guard let controlTrack = try await control.loadTracks(withMediaType: .video).first else { throw ScanFailure.unsupported }
    let controlReader = try MovieReader(control, controlTrack)
    guard let sampleBuffer = try controlReader.next(), let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
        throw ScanFailure.unsupported
    }
    let clearReference = thumbnailRGB(CIImage(cvPixelBuffer: buffer))
    controlReader.reader.cancelReading()
    var rows = [Summary](), exportFailures = [String]()
    for file in ["motion-60.mp4", "burst-120.webm", "variable-rate.mp4"] {
        guard let sample = samples.first(where: { $0.file == file }), let labels = sample.expectedFrames else {
            throw FilterError.message("Missing video control " + file)
        }
        let rates = file == "motion-60.mp4" ? [false, true] : [true]
        for fast in rates {
            // Compare the two bundled YOLO models on identical retained pictures.
            let profiles: [Profile] = file == "motion-60.mp4" && fast ? [.fast, .detail] : [.fast]
            for profile in profiles {
                var settings = Settings()
                settings.fastVideoFiltration = fast
                settings.profile = profile
                settings.color = "ff00ff"
                let result = try await pipeline(sample.url, settings: settings, policy: policy, expected: "Masked")
                rows.append(result.summary)
                // Keep measurements and frame evidence even if a release check fails afterward.
                let stem = file + "-" + (fast ? "fast-" : "full-") + profile.rawValue
                try result.exportReport(to: directory.appendingPathComponent(stem + ".json"))
                guard let video = result.summary.video, result.output != nil else {
                    throw FilterError.message("Movie scan failed for \(file): " + result.summary.reason)
                }
                let times: [CMTime]
                let duration: Double
                let audioDuration: Double?
                switch file {
                case "motion-60.mp4":
                    times = (0..<(fast ? 12 : 24)).map { CMTime(value: Int64($0), timescale: fast ? 30 : 60) }
                    duration = 0.4
                    audioDuration = 0.4
                case "burst-120.webm":
                    times = (0..<6).map { CMTime(value: Int64($0), timescale: 30) }
                    duration = 0.2
                    audioDuration = 0.4
                default:
                    times = [0, 6, 7, 12, 18].map { CMTime(value: Int64($0), timescale: 30) }
                    duration = 73.0 / 120
                    audioDuration = nil
                }
                try checkVideo(video.limitedTo30FPS == fast && video.sourceFrames == labels.count &&
                               result.summary.frames == times.count && video.droppedFrames == labels.count - times.count,
                               "Frame accounting changed for " + file)
                try checkVideo(result.summary.mismatchedFrames == [] &&
                               result.summary.decision == (file == "burst-120.webm" ? "Clear" : "Masked"),
                               "Frame decisions changed for " + file + " " + profile.rawValue)
                do {
                    try await inspectMovieOutput(result, sample: sample, sourceLabels: labels, times: times,
                                                 videoDuration: duration, audioDuration: audioDuration,
                                                 clearReference: file == "burst-120.webm" ? clearReference : nil)
                } catch {
                    // Only bundled QA controls reach this path. Preserve the actual
                    // pixels so a failed comparison can be diagnosed off the runner.
                    exportFailures.append(stem + " · " + error.localizedDescription)
                    if let out = result.output {
                        try FileManager.default.copyItem(at: out, to: directory.appendingPathComponent(stem + ".mov"))
                    }
                }
            }
        }
    }
    var fast = Settings()
    fast.fastVideoFiltration = true
    for stem in ["24", "2997", "30"] {
        let original = root.appendingPathComponent("timing/clear-" + stem + ".mp4")
        let result = try await pipeline(original, settings: fast, policy: policy)
        guard let out = result.output, result.summary.decision == "Clear", result.summary.frames == 6,
              result.summary.video?.limitedTo30FPS == false, result.summary.video?.droppedFrames == 0,
              try Data(contentsOf: out) == Data(contentsOf: original) else {
            throw FilterError.message("A clear lower-rate movie changed: " + stem)
        }
    }
    try pretty(rows).write(to: directory.appendingPathComponent("video-benchmark.json"), atomically: true, encoding: .utf8)
    if !exportFailures.isEmpty { throw FilterError.message(exportFailures.joined(separator: "\n")) }
}
