import AVFoundation
import CoreImage
import ImageIO

/// Read the packaged gallery files and their real encodings. The adult controls
/// are selected from metadata, and no artwork is copied to release diagnostics.
func verifyGalleryProtection(_ samples: [Sample], policy: Policy, into directory: URL) async throws {
    let sensitive = samples.filter { $0.protectedFrameLabels?.contains(true) == true }
    guard sensitive.count >= 4, sensitive.contains(where: { isMovieInput($0.url) }),
          sensitive.contains(where: { $0.url.pathExtension == "gif" }) else {
        throw FilterError.message("Missing adult gallery coverage across media formats.")
    }
    var evidence = [Summary]()
    for enabled in [true, false] {
        var settings = Settings()
        settings.style = .blur
        settings.nsfwBlock = enabled
        for sample in sensitive {
            let r = try await pipeline(sample.url, settings: settings, policy: policy, expected: sample.expected(settings))
            let stem = sample.file + (enabled ? "-block-on.json" : "-block-off.json")
            try r.exportReport(to: directory.appendingPathComponent(stem))
            guard let labels = sample.expectedFullBlocks(for: settings), let output = r.output,
                  r.summary.frames == labels.count, r.summary.mismatchedFrames == [],
                  (r.summary.fullyBlockedFrames ?? 0) == labels.filter({ $0 }).count,
                  sample.allowsGalleryPreview(r) == enabled else {
                throw FilterError.message("Adult gallery routing " + stem + " · " + r.summary.reason +
                                          " · mismatched frames " + String(describing: r.summary.mismatchedFrames))
            }
            func inspect(_ frame: CIImage, index: Int, tolerance: UInt8) throws {
                guard labels.indices.contains(index) else { throw FilterError.message("Extra exported frame in " + stem) }
                let trace = try r.frame(at: index + 1)
                let pixels = verificationPixels(frame, topRect: unit)
                let black = !pixels.isEmpty && stride(from: 0, to: pixels.count, by: 4).allSatisfy { i in
                    pixels[i] <= tolerance && pixels[i + 1] <= tolerance &&
                    pixels[i + 2] <= tolerance && pixels[i + 3] == 255
                }
                guard black == labels[index], (trace.adult != nil) == enabled,
                      (trace.adult?.blocksFrame ?? false) == labels[index] else {
                    throw FilterError.message("Incorrect exported pixels or adult routing in " + stem + " frame " + String(index + 1))
                }
            }
            if isMovieInput(sample.url) {
                let asset = AVURLAsset(url: output)
                guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ScanFailure.unsupported }
                let reader = try MovieReader(asset, track)
                defer { reader.reader.cancelReading() }
                var count = 0
                while let buffer = try reader.next() {
                    guard let image = CMSampleBufferGetImageBuffer(buffer) else { throw ScanFailure.unsupported }
                    try inspect(CIImage(cvPixelBuffer: image), index: count, tolerance: 8)
                    count += 1
                }
                guard count == labels.count else { throw FilterError.message("Lost exported movie frames in " + stem) }
            } else {
                guard let src = CGImageSourceCreateWithURL(output as CFURL, nil),
                      CGImageSourceGetCount(src) == labels.count else { throw ScanFailure.unsupported }
                for i in labels.indices {
                    guard let cg = CGImageSourceCreateImageAtIndex(src, i, nil) else { throw ScanFailure.unsupported }
                    try inspect(CIImage(cgImage: cg), index: i, tolerance: 0)
                }
            }
            evidence.append(r.summary)
        }
    }
    try pretty(evidence).write(to: directory.appendingPathComponent("gallery-protection.json"), atomically: true, encoding: .utf8)
}
