import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Foundation

struct ResultFile: Sendable, Identifiable {
    let id = UUID()
    let summary: Summary
    let output, preview, originalPreview: URL?
    let log: URL
    let firstFrame: FrameRecord?
    var input: URL { log.deletingLastPathComponent().appendingPathComponent("original").appendingPathComponent(summary.file) }
    func frame(at index: Int) throws -> FrameRecord {
        guard index > 0, index <= summary.frames else { throw FilterError.message("Choose an inspected frame.") }
        let reader = try FileHandle(forReadingFrom: log); defer { try? reader.close() }
        var pending = Data(), line = 0
        while let chunk = try reader.read(upToCount:65536), !chunk.isEmpty {
            pending.append(chunk)
            while let nl = pending.firstIndex(of:10) {
                line += 1
                if line == index { return try JSONDecoder().decode(FrameRecord.self,from:pending[..<nl]) }
                pending.removeSubrange(...nl)
            }
        }
        throw FilterError.message("Frame record is missing.")
    }
    func exportReport(to url: URL) throws {
        // Stream the frame log so a long movie need never be held in RAM.
        let staging = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staging) }
        try Data(("{\"summary\":" + pretty(summary) + ",\"frames\":[\n").utf8).write(to: staging)
        let out = try FileHandle(forWritingTo: staging); defer { try? out.close() }
        try out.seekToEnd()
        let source = try FileHandle(forReadingFrom: log); defer { try? source.close() }
        var pending = Data(), first = true
        while let data = try source.read(upToCount: 65536), !data.isEmpty {
            pending.append(data)
            while let nl = pending.firstIndex(of: 10) {
                if !first { try out.write(contentsOf: Data(",\n".utf8)) }
                try out.write(contentsOf: pending[..<nl]); first = false
                pending.removeSubrange(...nl)
            }
        }
        try out.write(contentsOf: Data("\n]}\n".utf8)); try out.synchronize()
        if FileManager.default.fileExists(atPath: url.path) { _ = try FileManager.default.replaceItemAt(url, withItemAt: staging) }
        else { try FileManager.default.moveItem(at: staging, to: url) }
    }
}
let workRoot = SessionStorage.directory

// One pipeline owns each job and awaits each serial media pass before accessing its results.
// Cancellation is the only concurrent mutation and has its own lock.
final class Job: @unchecked Sendable {
    let folder: URL
    let records: FileHandle
    let movieProgress: MovieProgress?
    let overlapDetectors: Bool
    private let mediaQueue = DispatchQueue(label: "com.pmeir99.filter-only.media", qos: .userInitiated)
    private let cancellation = CancellationState()
    private final class CancellationState: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        func cancel() { lock.withLock { cancelled = true } }
        func check() throws { if lock.withLock({ cancelled }) { throw CancellationError() } }
    }
    let start: Double
    var summary: Summary
    var firstFrame: FrameRecord?
    var preview: URL?
    var originalPreview: URL?
    private var expectedMaskOnOutput = false
    private var detailCache: FaceAttributeCache?
    init(file: URL, settings: Settings, policy: Policy, expected: String?, movieProgress: MovieProgress?,
         overlapDetectors: Bool, receivedAt: Double) throws {
        start = receivedAt
        self.movieProgress = movieProgress
        self.overlapDetectors = overlapDetectors
        folder = workRoot.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let log = folder.appendingPathComponent("frames.jsonl")
        try Data().write(to: log); records = try FileHandle(forWritingTo: log)
        summary = Summary(file: file.lastPathComponent, settings: settings, policy: policy, expected: expected)
        ResourceLog.shared.event("job-start", ["job": folder.lastPathComponent, "inputType": file.pathExtension, "model": settings.workflowModel?.label ?? settings.profile.rawValue, "target": settings.coverageLabel])
        if settings.checksAdult { summary.fullyBlockedFrames = 0 }
        if expected != nil, let sample = (try? Sample.all())?.first(where: { $0.file == file.lastPathComponent }),
           let labels = sample.expectedFrames(for: settings) {
            summary.expectedFrames = labels
            summary.expectedFullBlocks = sample.expectedFullBlocks(for: settings)
            summary.mismatchedFrames = []
        }
    }
    /// Vision and the codecs can wait for their own dispatch work. Suspend the
    /// caller while a regular dispatch worker runs this file's synchronous pass.
    func onMediaQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try Task.checkCancellation()
        let cancellation = self.cancellation
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                mediaQueue.async {
                    continuation.resume(with: Result {
                        try cancellation.check()
                        return try autoreleasepool(invoking: work)
                    })
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }
    func checkCancellation() throws {
        try cancellation.check()
    }
    func time<T>(_ stage: String, _ work: () throws -> T) rethrows -> T {
        let t = clockMS()
        defer {
            let elapsed = clockMS()-t
            if let i = summary.stages.firstIndex(where: { $0.stage == stage }) {
                summary.stages[i] = Measurement(stage: stage, ms: summary.stages[i].ms + elapsed)
            } else { summary.stages.append(Measurement(stage: stage, ms: elapsed)) }
        }
        return try work()
    }
    func record(_ frame: FrameRecord) throws {
        var f = frame
        let labelIndex = (f.sourceFrame ?? f.index) - 1
        if let labels = summary.expectedFrames, labels.indices.contains(labelIndex) {
            f.expected = labels[labelIndex]
            if f.expected == "Masked" { expectedMaskOnOutput = true }
            if let fullBlocks = summary.expectedFullBlocks, fullBlocks.indices.contains(labelIndex) {
                f.expectedFullyBlocked = fullBlocks[labelIndex]
            }
            let wrongCoverage = f.expectedFullyBlocked.map { $0 != (f.decision == "Masked" && f.adult?.blocksFrame == true) } ?? false
            if f.decision != f.expected || wrongCoverage { summary.mismatchedFrames?.append(f.index) }
        }
        var data = try JSONEncoder().encode(f); data.append(10); try records.write(contentsOf: data)
        summary.frames += 1
        if f.decision == "Masked" { summary.maskedFrames += 1 }
        let blocked = f.adult?.blocksFrame == true && f.decision == "Masked"
        if blocked { summary.fullyBlockedFrames = (summary.fullyBlockedFrames ?? 0) + 1 }
        if firstFrame == nil || (blocked && firstFrame?.adult?.blocksFrame != true)
            || (f.decision == "Masked" && firstFrame?.decision != "Masked") { firstFrame = f }
        ResourceLog.shared.event("frame", ["job": folder.lastPathComponent, "index": f.index, "decision": f.decision, "ms": f.ms,
            "stages": f.stages.map { ["operation":$0.stage,"ms":$0.ms] }, "models": f.models.map { ["operation":$0.stage,"ms":$0.ms] }])
        for m in f.models { summary.models[m.stage, default: 0] += m.ms }
    }
    /// Returns nil only after every selected detector ran successfully and cleared this frame.
    func frame(_ thumbnail: CGImage, size: CGSize, time: Double? = nil,
               sourceFrame: Int? = nil, outputTime: Double? = nil,
               fullImage: () throws -> CIImage) throws -> CIImage? {
        let trace = ScanTimings(), started = clockMS(), index = summary.frames + 1
        let settings = summary.settings, policy = summary.policy
        var unpainted: CIImage?
        var adult: AdultScreening?
        var reason = "", painted: CIImage?, state = "Failed"
        do {
            try ScanTimings.recording(trace) {
                if settings.checksAdult {
                    trace.next("NSFW Block")
                    let assessment = try self.time("Full-frame content check") { try screenAdultContent(thumbnail, policy: policy, artwork: settings.artworkRecovery) }
                    adult = assessment
                    if assessment.blocksFrame {
                        trace.next("Opaque frame")
                        painted = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
                        state = "Masked"
                        reason = "NSFW Block covered the entire frame (score \(String(format: "%.3f", assessment.score)), threshold \(assessment.threshold))."
                        return
                    }
                }
                trace.collectPersonDetails = settings.estimatesPeople
                if settings.estimatesPeople && time != nil && detailCache == nil { detailCache = FaceAttributeCache() }
                var route: RouteChoice?
                var routeError: String?
                if time == nil && settings.automaticRouting && settings.profile == .fast && settings.workflowModel == nil {
                    do { route = try self.time("Choose photo route") { try ImageRouting.choose(thumbnail) } }
                    catch { routeError = "Router unavailable · " + error.localizedDescription }
                }
                let (people, explanation) = try self.time("Recognize and confirm regions") { try detectFrame(thumbnail, size: size, settings: settings, policy: policy,
                                                            trace: trace, overlapDetectors: overlapDetectors, detailCache: detailCache, route: route) }
                reason = [routeError, explanation].compactMap { $0 }.joined(separator: " · ")
                if let people {
                    trace.next("full-resolution decode")
                    let original = try self.time("Decode original for edits") { try fullImage() }
                    unpainted = original
                    painted = try self.time("Build mask and treatment") { try compose(original, people: people,
                                          opaqueJPEG: false, settings: settings.environment, trace: trace) }
                }
                state = painted == nil ? "Clear" : "Masked"
            }
        } catch {
            reason = trace.phase + " · " + error.localizedDescription
            trace.next("failed")
            try record(FrameRecord(index: index, width: Int(size.width), height: Int(size.height), timestampSeconds: time,
                                   decision: state, reason: reason, ms: clockMS()-started, stages: trace.stages, models: trace.models, findings: trace.findings,
                                   sourceFrame: sourceFrame, outputTimestampSeconds: outputTime, adult: adult,
                               personDetails: trace.personDetails, personDetailsError: trace.personDetailsError))
            throw FilterError.message(reason)
        }
        trace.next("complete")
        try record(FrameRecord(index: index, width: Int(size.width), height: Int(size.height), timestampSeconds: time,
                               decision: state, reason: reason, ms: clockMS()-started, stages: trace.stages, models: trace.models, findings: trace.findings,
                               sourceFrame: sourceFrame, outputTimestampSeconds: outputTime, adult: adult,
                               personDetails: trace.personDetails, personDetailsError: trace.personDetailsError))
        if firstFrame?.index == index { try self.time("Render and save previews") {
            let source = painted ?? CIImage(cgImage: thumbnail)
            let scale = min(1.0, 820 / max(source.extent.width,source.extent.height))
            let image = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            guard let png = context.pngRepresentation(of: image, format: .RGBA8, colorSpace: rgb) else {
                throw FilterError.message("Could not render the filtered preview.")
            }
            let url = folder.appendingPathComponent("preview.png")
            try png.write(to: url, options: .atomic)
            preview = url
            originalPreview = painted == nil ? url : nil
            if let unpainted {
                let before = unpainted.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                let originalURL = folder.appendingPathComponent("original-preview.png")
                if let bytes = context.pngRepresentation(of: before, format: .RGBA8, colorSpace: rgb) {
                    try bytes.write(to: originalURL, options: .atomic)
                    originalPreview = originalURL
                }
            }
        } }
        return painted
    }

    func finish(output: URL?, error: Error?) -> ResultFile {
        try? records.close()
        if let error { summary.decision = "Failed"; summary.reason = error.localizedDescription }
        else {
            summary.decision = summary.maskedFrames > 0 ? "Masked" : "Clear"
            summary.reason = summary.frames == 1 ? firstFrame?.reason ?? "" : "\(summary.maskedFrames) of \(summary.frames) frames or pages masked."
            if let video = summary.video {
                summary.reason = "\(summary.maskedFrames) of \(summary.frames) output frames masked."
                if video.limitedTo30FPS, summary.expectedFrames != nil {
                    summary.expected = expectedMaskOnOutput ? "Masked" : "Clear"
                }
            }
            if summary.frames > 1, let blocked = summary.fullyBlockedFrames, blocked > 0 {
                summary.reason += " NSFW Block fully covered \(blocked)."
            }
        }
        summary.totalMS = clockMS()-start
        let measured = summary.stages.reduce(0) { $0 + $1.ms }
        summary.wallBreakdown = summary.stages + [Measurement(stage: "Setup, scheduling and other work", ms: max(0, summary.totalMS - measured))]
        ResourceLog.shared.event("job-end", ["job":folder.lastPathComponent,"decision":summary.decision,"ms":summary.totalMS,
            "breakdown":(summary.wallBreakdown ?? []).map { ["operation":$0.stage,"ms":$0.ms] }])
        return ResultFile(summary: summary, output: error == nil ? output : nil, preview: error == nil ? preview : nil,
                          originalPreview: error == nil ? originalPreview : nil,
                          log: folder.appendingPathComponent("frames.jsonl"), firstFrame: firstFrame)
    }
}

func isMovieInput(_ url: URL) -> Bool {
    let ext = url.pathExtension.lowercased()
    return ExtraMedia.movies.contains(ext) || ext == "m4v" || UTType(filenameExtension: ext)?.conforms(to: .movie) == true
}

func pipeline(_ url: URL, settings: Settings, policy: Policy, expected: String? = nil, warmup: Task<Void, Never>? = nil,
              movieProgress: MovieProgress? = nil, overlapDetectors: Bool = true, receivedAt: Double = clockMS()) async throws -> ResultFile {
    let job = try Job(file: url, settings: settings, policy: policy, expected: expected,
                      movieProgress: movieProgress, overlapDetectors: overlapDetectors, receivedAt: receivedAt)
    do {
        try Task.checkCancellation()
        let originals = job.folder.appendingPathComponent("original")
        try FileManager.default.createDirectory(at:originals,withIntermediateDirectories:false)
        let input = originals.appendingPathComponent(url.lastPathComponent)
        try job.time("Snapshot input") { try FileManager.default.copyItem(at: url, to: input) }
        if !isMovieInput(url) { job.summary.inputMetadata = job.time("Read source metadata") { InputMetadata.capture(input) } }
        if let warmup {
            let t = clockMS(); await warmup.value
            job.summary.stages.append(Measurement(stage:"Wait for model warmup",ms:clockMS()-t))
        }
        try Task.checkCancellation()
        let mediaType = UTType(filenameExtension: url.pathExtension)
        let out: URL
        let ext = url.pathExtension.lowercased()
        if ExtraMedia.movies.contains(ext) || ExtraMedia.stills.contains(ext) {
            let video = ExtraMedia.movies.contains(ext), start = clockMS()
            job.summary.inputType = (video ? "Video / " : "Image / ") + ext.uppercased() + " (FFmpeg)"
            let decoded = try await ExtraMedia.decode(input,folder:job.folder,video:video,progress:movieProgress)
            defer { try? FileManager.default.removeItem(at:decoded) }
            job.summary.stages.append(Measurement(stage:"Decode with FFmpeg 9.1",ms:clockMS()-start))
            if video { out = try await movie(decoded, job: job, originalFile: input) }
            else { out = try await job.onMediaQueue { try rasters(decoded, job: job, original: input) } }
        } else if isMovieInput(url) {
            job.summary.inputType = "Video / " + ext.uppercased()
            out = try await movie(input, job: job)
        } else if mediaType?.conforms(to: .audio) == true {
            throw FilterError.message("This audio file has no supported visual track. Open its artwork as an image.")
        } else if ["svg","svgz"].contains(ext) {
            job.summary.inputType = ext.uppercased()
            out = try await job.onMediaQueue {
                let rendered = try job.time("Rasterize SVG") { try renderSVG(input, folder: job.folder) }
                return try rasters(rendered, job: job, original: input)
            }
        } else if mediaType == .pdf || (try? prefix(input, length: 5)) == Data("%PDF-".utf8) {
            out = try await job.onMediaQueue { try pdf(input, job: job) }
        } else { out = try await job.onMediaQueue { try rasters(input, job: job, original: input) } }
        try Task.checkCancellation()
        job.summary.outputType = out.pathExtension.uppercased()
        let result = job.finish(output: out, error: nil)
        movieProgress?.stage(.complete, fraction: 1)
        return result
    } catch {
        if error is CancellationError || Task.isCancelled {
            ResourceLog.shared.event("job-cancel", ["job":job.folder.lastPathComponent])
            try? job.records.close()
            try? FileManager.default.removeItem(at: job.folder)
            throw CancellationError()
        }
        return job.finish(output: nil, error: error)
    }
}

func prefix(_ url: URL, length: Int) throws -> Data {
    let f = try FileHandle(forReadingFrom: url); defer { try? f.close() }
    return try f.read(upToCount: length) ?? Data()
}
func validateSize(_ width: Int, _ height: Int) throws {
    guard width > 0, height > 0, width <= 80_000_000 / height else {
        throw FilterError.message("Invalid dimensions or frame exceeds the 80 megapixel working limit.")
    }
}
func cg(_ image: CIImage) throws -> CGImage {
    guard let result = context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: rgb) else {
        throw FilterError.message("Core Image could not render this frame.")
    }
    return result
}
func scaled(_ image: CIImage, edge: CGFloat) throws -> CGImage {
    let scale = min(1, edge / max(image.extent.width,image.extent.height))
    return try cg(image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)))
}
