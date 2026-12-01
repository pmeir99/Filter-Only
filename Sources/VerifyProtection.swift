import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

private struct ProtectionTiming: Codable {
    let count: Int
    let medianMS, p95MS: Double

    init(_ values: [Double]) {
        let sorted = values.sorted()
        count = sorted.count
        medianMS = sorted[(sorted.count - 1) / 2]
        p95MS = sorted[Int(ceil(0.95 * Double(sorted.count))) - 1]
    }
}

private func requireProtection(_ value: Bool, _ message: String) throws {
    if !value { throw FilterError.message(message) }
}

private func opaqueBlack(_ image: CIImage, tolerance: UInt8 = 0) -> Bool {
    let data = verificationPixels(image, topRect: unit)
    return !data.isEmpty && stride(from: 0, to: data.count, by: 4).allSatisfy {
        data[$0] <= tolerance && data[$0+1] <= tolerance && data[$0+2] <= tolerance && data[$0+3] == 255
    }
}

private func verifyCoverage(_ samples: [Sample], foot: URL, policy: Policy) async throws {
    guard let portrait = samples.first(where: { $0.file == "portrait.jpg" }),
          let palm = samples.first(where: { $0.file == "palm.png" }) else { throw ScanFailure.unsupported }
    var settings = Settings()
    settings.nsfwBlock = false
    settings.color = "ff00ff"
    settings.target = .people
    let suit = CGRect(x: 0.47, y: 0.66, width: 0.08, height: 0.07)
    func fraction(_ image: CIImage, _ rect: CGRect) -> Double {
        let p = verificationPixels(image, topRect: rect)
        guard !p.isEmpty else { return 0 }
        var painted = 0
        for i in stride(from: 0, to: p.count, by: 4) {
            if p[i] > 248 && p[i + 1] < 7 && p[i + 2] > 248 { painted += 1 }
        }
        return Double(painted) / Double(p.count / 4)
    }
    for profile in [Profile.fast, .detail, .medium, .large, .extraLarge] {
        settings.profile = profile
        let r = try await pipeline(portrait.url, settings: settings, policy: policy)
        guard let output = r.output, let painted = CIImage(contentsOf: output), let model = profile.modelName else { throw ScanFailure.unsupported }
        try requireProtection(r.summary.models[model + " inference"] != nil && fraction(painted, suit) > 0.75 &&
                              fraction(painted, CGRect(x:0.40,y:0.16,width:0.06,height:0.07)) > 0.75,
                              "Missing full-person face or clothing coverage in " + profile.rawValue)
    }
    settings.skinOnly = true
    settings.shape = .rectangle
    settings.margin = 0.2
    for (url, skin, background) in [
        (foot, CGRect(x:0.43,y:0.51,width:0.05,height:0.04), CGRect(x:0.05,y:0.77,width:0.10,height:0.10)),
        (palm.url, CGRect(x:0.49,y:0.51,width:0.04,height:0.05), CGRect(x:0.83,y:0.11,width:0.09,height:0.08))
    ] {
        let r = try await pipeline(url, settings: settings, policy: policy)
        guard let output = r.output, let image = CIImage(contentsOf: output) else { throw ScanFailure.unsupported }
        try requireProtection(fraction(image, skin) > 0.7 && fraction(image, background) < 0.02 &&
                              !r.summary.models.keys.contains(where: { $0.hasPrefix("yolo26") }),
                              "Skin-only output missed the skin or painted the background in " + url.lastPathComponent)
    }
}

private func verifyCompressedPeople(_ samples: [Sample], policy: Policy, directory: URL) async throws {
    guard let sample = samples.first(where: { $0.file == "variable-rate.mp4" }) else { throw ScanFailure.unsupported }
    for target in [Target.people, .skin] {
        var settings = Settings()
        settings.target = target
        settings.color = "ff00ff"
        settings.nsfwBlock = false
        let r = try await pipeline(sample.url, settings: settings, policy: policy, expected: "Masked")
        let name = "compressed-" + (settings.skinOnly ? "skin" : "person") + ".json"
        try r.exportReport(to: directory.appendingPathComponent(name))
        guard r.summary.mismatchedFrames == [], r.summary.frames == sample.expectedFrames?.count,
              let url = r.output else {
            throw FilterError.message("Compressed " + target.label + " · " + r.summary.reason + " · frames " +
                                      String(describing: r.summary.mismatchedFrames))
        }
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ScanFailure.unsupported }
        let reader = try MovieReader(asset, track)
        defer { reader.reader.cancelReading() }
        func maskFraction(_ image: CIImage, _ rect: CGRect) -> Double {
            let data = verificationPixels(image, topRect: rect)
            var painted = 0
            for i in stride(from: 0, to: data.count, by: 4) {
                if data[i] > 175 && data[i + 1] < 85 && data[i + 2] > 175 { painted += 1 }
            }
            return Double(painted) / Double(max(1, data.count / 4))
        }
        var index = 0
        while let sample = try reader.next() {
            index += 1
            if index != 2 && index != 4 { continue }
            guard let raw = CMSampleBufferGetImageBuffer(sample) else { throw ScanFailure.unsupported }
            let image = CIImage(cvPixelBuffer: raw)
            let face = maskFraction(image, CGRect(x: 0.40, y: 0.16, width: 0.06, height: 0.07))
            let suit = maskFraction(image, CGRect(x: 0.47, y: 0.66, width: 0.08, height: 0.07))
            try requireProtection(face > 0.5 && (settings.skinOnly ? suit < 0.05 : suit > 0.5),
                                  "Compressed " + target.label + " frame " + String(index) +
                                  " · painted face " + String(face) + ", flight suit " + String(suit))
        }
    }
}

/// Keep original museum controls and visual comparisons out of release diagnostics.
func verifyProtection(_ samples: [Sample], policy: Policy, fixtures: URL, report: URL) async throws {
    let scratch = workRoot.appendingPathComponent("protection-checks")
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    func fixture(_ name: String) throws -> URL {
        guard let source = CGImageSourceCreateWithURL(fixtures.appendingPathComponent(name) as CFURL, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 640] as CFDictionary) else { throw FilterError.message("Missing QA fixture " + name) }
        let url = scratch.appendingPathComponent(name + ".png")
        try context.writePNGRepresentation(of: CIImage(cgImage: thumb), to: url, format: .RGBA8, colorSpace: rgb)
        return url
    }
    let positive = try ["qa-maja.jpg", "qa-odalisque.jpg", "qa-standing.jpg", "qa-seated.jpg"].map(fixture)
    let foot = try fixture("qa-foot.jpg")
    try await verifyCoverage(samples, foot: foot, policy: policy)
    try await verifyCompressedPeople(samples, policy: policy, directory: report.deletingLastPathComponent())
    guard let clear = samples.first(where: { $0.file == "coffee.tiff" }),
          let portrait = samples.first(where: { $0.file == "portrait.jpg" }) else { throw ScanFailure.unsupported }
    let inputs = [clear.url, positive[0], portrait.url, positive[1], foot, positive[2], positive[3]]
    var measurements = [String: [Double]]()
    var settings = Settings()
    settings.target = .people
    settings.style = .blur
    var checksPerCount = [Int: Int]()
    // Alternate order to reduce cache bias. Pass zero warms both paths and verifies all pixels.
    for pass in 0...5 {
        for url in inputs {
            let blocked = positive.contains(url)
            for enabled in (pass.isMultiple(of: 2) ? [false, true] : [true, false]) {
                settings.nsfwBlock = enabled
                let r = try await pipeline(url, settings: settings, policy: policy)
                guard let frame = r.firstFrame, let output = r.output, let preview = r.preview else {
                    throw FilterError.message("No output for protection check: " + r.summary.reason)
                }
                let shouldBlock = enabled && blocked
                try requireProtection((frame.adult?.blocksFrame ?? false) == shouldBlock &&
                                      (frame.adult != nil) == enabled &&
                                      (r.summary.models["AdultContent inference"] != nil) == enabled &&
                                      (r.summary.models["yolo26n-seg inference"] != nil) == !shouldBlock,
                                      "Incorrect classifier or person routing for " + url.lastPathComponent)
                if let a = frame.adult {
                    let borderline = a.primaryScore < a.threshold && a.primaryScore >= a.threshold * policy.reviewFraction
                    try requireProtection(a.views == (borderline ? 2 : 1) + (a.artworkReviewed == true ? 1 : 0) && a.score >= a.primaryScore,
                                          "Incorrect adult review routing for " + url.lastPathComponent)
                    checksPerCount[a.views, default: 0] += 1
                }
                if pass == 0 {
                    guard let resultImage = CIImage(contentsOf: output), let previewImage = CIImage(contentsOf: preview) else { throw ScanFailure.unsupported }
                    try requireProtection(opaqueBlack(resultImage) == shouldBlock && opaqueBlack(previewImage) == shouldBlock &&
                                          (r.originalPreview == nil) == shouldBlock, "Incorrect export, preview or reveal behavior")
                } else {
                    let key = (blocked ? "adult" : "ordinary") + (enabled ? "On" : "Off")
                    measurements[key, default: []].append(r.summary.totalMS)
                    if let assessment = frame.adult { measurements["adultCheck", default: []].append(assessment.ms) }
                    if !enabled, let ms = r.summary.models["yolo26n-seg inference"] {
                        measurements["nanoInference", default: []].append(ms)
                    }
                }
            }
        }
    }
    try requireProtection((checksPerCount[1] ?? 0) > 0, "The fast single-view path did not run.")
    // Force the two-view path at the primary score measured through this platform's decoder.
    // Core Graphics and Pillow can resample the same high-resolution photograph differently.
    guard let standing = CGImageSourceCreateWithURL(positive[2] as CFURL, nil),
          let cg = CGImageSourceCreateImageAtIndex(standing, 0, nil) else { throw ScanFailure.unsupported }
    let probe = try screenAdultContent(cg, policy: policy)
    var fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(policy)) as! [String: Any]
    fields["adultThreshold"] = min(0.99, probe.primaryScore + 0.01)
    fields["adultReviewFraction"] = 0.05
    let reviewPolicy = try Policy.parse(JSONSerialization.data(withJSONObject: fields))
    let second = try screenAdultContent(cg, policy: reviewPolicy)
    try requireProtection(second.views == 2 && second.score >= second.primaryScore, "Missing borderline full-frame review.")

    guard let art = CIImage(contentsOf: positive[0]) else { throw ScanFailure.unsupported }
    let alphaInput = scratch.appendingPathComponent("alpha.png")
    let canvas = CIImage(color: .clear).cropped(to: art.extent)
    let withAlpha = art.cropped(to: art.extent.insetBy(dx: 2, dy: 2)).composited(over: canvas)
    try context.writePNGRepresentation(of: withAlpha, to: alphaInput, format: .RGBA8, colorSpace: rgb)
    settings.nsfwBlock = true
    settings.style = .pixelate
    let alpha = try await pipeline(alphaInput, settings: settings, policy: policy)
    guard let alphaOutput = alpha.output, let painted = CIImage(contentsOf: alphaOutput) else { throw ScanFailure.unsupported }
    try requireProtection(alpha.summary.fullyBlockedFrames == 1 && alpha.originalPreview == nil && opaqueBlack(painted),
                          "Pixelation or transparent input allowed an unblocked pixel.")
    let tiff = scratch.appendingPathComponent("mixed.tiff")
    guard let writer = CGImageDestinationCreateWithURL(tiff as CFURL, UTType.tiff.identifier as CFString, 3, nil) else { throw ScanFailure.unsupported }
    for url in [clear.url, positive[0], portrait.url] {
        guard let image = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw ScanFailure.unsupported }
        CGImageDestinationAddImageFromSource(writer, image, 0, nil)
    }
    guard CGImageDestinationFinalize(writer) else { throw ScanFailure.unsupported }
    settings.nsfwBlock = true
    let mixed = try await pipeline(tiff, settings: settings, policy: policy)
    guard mixed.summary.fullyBlockedFrames == 1, mixed.originalPreview == nil, mixed.firstFrame?.index == 2,
          let out = mixed.output, let frames = CGImageSourceCreateWithURL(out as CFURL, nil), CGImageSourceGetCount(frames) == 3 else {
        throw FilterError.message("A mixed sequence lost its blocked frame or exposed an original preview")
    }
    for i in 0..<3 {
        guard let cg = CGImageSourceCreateImageAtIndex(frames, i, nil) else { throw ScanFailure.unsupported }
        try requireProtection(opaqueBlack(CIImage(cgImage: cg)) == (i == 1), "Incorrect mixed-sequence output")
    }
    let movie = try await pipeline(fixtures.appendingPathComponent("qa-mixed.mp4"), settings: settings, policy: policy)
    guard movie.summary.frames == 6, movie.summary.fullyBlockedFrames == 2, let video = movie.output else {
        throw FilterError.message("The movie did not block exactly the two adult frames.")
    }
    let asset = AVURLAsset(url: video)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ScanFailure.unsupported }
    let reader = try MovieReader(asset, track)
    defer { reader.reader.cancelReading() }
    var index = 0
    while let sample = try reader.next() {
        guard let pixels = CMSampleBufferGetImageBuffer(sample) else { throw ScanFailure.unsupported }
        try requireProtection(opaqueBlack(CIImage(cvPixelBuffer: pixels), tolerance: 8) == (2...3).contains(index),
                              "Incorrect black-frame placement in the encoded movie.")
        index += 1
    }
    try requireProtection(index == 6, "The protected movie changed its frame count.")
    let data = measurements.mapValues(ProtectionTiming.init)
    try pretty(data).write(to: report, atomically: true, encoding: .utf8)
}
