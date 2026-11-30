import AVFoundation
import CoreImage

final class MovieReader {
    let reader: AVAssetReader, output: AVAssetReaderTrackOutput
    init(_ asset: AVAsset, _ track: AVAssetTrack) throws {
        reader = try AVAssetReader(asset: asset)
        output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw FilterError.message("This video codec cannot be decoded.") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? ScanFailure.unsupported }
    }
    func next() throws -> CMSampleBuffer? {
        if let sample = output.copyNextSampleBuffer() { return sample }
        guard reader.status == .completed else { throw reader.error ?? FilterError.message("Video decoding ended early.") }
        return nil
    }
}
private final class MovieWriter {
    let writer: AVAssetWriter, input: AVAssetWriterInput
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
    let width, height: Int
    init(url: URL, size: CGSize, timeScale: CMTimeScale) throws {
        width = (Int(size.width)+1)/2*2; height = (Int(size.height)+1)/2*2
        writer = try AVAssetWriter(outputURL:url,fileType:.mov)
        input = AVAssetWriterInput(mediaType:.video, outputSettings:[
            AVVideoCodecKey:AVVideoCodecType.h264, AVVideoWidthKey:width, AVVideoHeightKey:height])
        input.mediaTimeScale = timeScale
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input, sourcePixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String:width,
            kCVPixelBufferHeightKey as String:height, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String:Any]])
        guard writer.canAdd(input) else { throw ScanFailure.unsupported }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ScanFailure.unsupported }
        writer.startSession(atSourceTime:.zero)
    }
    func append(_ image: CIImage, at t: CMTime, job: Job) throws {
        let deadline = clockMS()+30_000
        while !input.isReadyForMoreMediaData {
            try job.checkCancellation()
            guard writer.status == .writing, clockMS()<deadline else { throw writer.error ?? FilterError.message("Video encoder stalled.") }
            Thread.sleep(forTimeInterval:0.002)
        }
        var dest: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool,
              CVPixelBufferPoolCreatePixelBuffer(nil,pool,&dest) == kCVReturnSuccess, let dest else { throw ScanFailure.unsupported }
        let bounds = CGRect(x:0,y:0,width:width,height:height)
        let filled = image.composited(over:CIImage(color:.black).cropped(to:bounds))
        context.render(filled,to:dest,bounds:bounds,colorSpace:rgb)
        guard adaptor.append(dest,withPresentationTime:t) else { throw writer.error ?? ScanFailure.unsupported }
    }
}
/// A WebM millisecond clock can place consecutive 30 fps pictures 33 or 34 ms
/// apart. Carry timing debt across a burst so that sustained excess still counts.
struct VideoRateProbe {
    private var earliest: Double?
    mutating func exceeds30(at time: CMTime) throws -> Bool {
        guard time.isNumeric else { throw FilterError.message("Missing video presentation time.") }
        let seconds = time.seconds
        let deadline = earliest ?? seconds
        earliest = max(seconds, deadline) + 1.0 / 30
        return deadline - seconds > 0.001_001
    }
}

private func needsVideoCap(_ asset: AVAsset, _ track: AVAssetTrack, range: CMTimeRange,
                           nominalFPS: Double?, job: Job) throws -> Bool {
    if let rate = nominalFPS, rate > 30 { return true }
    var probe = VideoRateProbe()
    func inspect(_ time: CMTime) throws -> Bool {
        job.movieProgress?.timeline(.cadence, at: (time - range.start).seconds, duration: range.duration.seconds)
        return try probe.exceeds30(at: time)
    }
    // Sample tables expose presentation order even for codecs with B-frames.
    // Only formats without a timing cursor need a separate decode to find a burst.
    if let cursor = track.makeSampleCursor(presentationTimeStamp: range.start) {
        repeat {
            try job.checkCancellation()
            let time = cursor.presentationTimeStamp
            if time >= range.end { break }
            if time >= range.start, try inspect(time) { return true }
        } while cursor.stepInPresentationOrder(byCount: 1) == 1
    } else {
        let reader = try MovieReader(asset, track)
        defer { reader.reader.cancelReading() }
        while let sample = try reader.next() {
            try job.checkCancellation()
            if try inspect(CMSampleBufferGetPresentationTimeStamp(sample)) { return true }
        }
    }
    return false
}

/// Pick the source picture visible at each 30 Hz tick. A picture held across
/// multiple ticks needs only one output sample. A picture between ticks has none.
func videoTick(start: CMTime, end: CMTime, origin: CMTime) -> CMTime? {
    let offset = CMTimeConvertScale(start - origin, timescale: 30, method: .roundTowardPositiveInfinity)
    let tick = origin + offset
    return tick < end ? tick : nil
}

private func filterFrames(_ asset: AVAsset, track: AVAssetTrack, range: CMTimeRange, transform: CGAffineTransform,
                          timeScale: CMTimeScale, nominalFPS: Double?, output: URL, job: Job) throws -> MovieWriter? {
    let progress = job.movieProgress
    let capped = try job.time("Read video cadence") {
        try job.summary.settings.fastVideoFiltration && needsVideoCap(asset, track, range: range, nominalFPS: nominalFPS, job: job)
    }
    job.summary.video?.limitedTo30FPS = capped
    let linear = CGAffineTransform(a:transform.a,b:-transform.b,c:-transform.c,d:transform.d,tx:0,ty:0)
    func raster(_ sample: CMSampleBuffer) throws -> CIImage {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { throw ScanFailure.unsupported }
        try validateSize(CVPixelBufferGetWidth(buffer),CVPixelBufferGetHeight(buffer))
        let img = CIImage(cvPixelBuffer:buffer).transformed(by:linear)
        return img.transformed(by:CGAffineTransform(translationX:-img.extent.minX,y:-img.extent.minY))
    }
    let reader = try MovieReader(asset, track)
    var encoder: MovieWriter?
    var completed = false
    defer {
        if !completed && encoder?.writer.status == .writing { encoder?.writer.cancelWriting() }
        reader.reader.cancelReading()
    }
    func readFrame() throws -> CMSampleBuffer? {
        try job.time("Decode video samples") { try reader.next() }
    }
    func filtered(through time: CMTime) {
        progress?.timeline(.filtering, at: (time - range.start).seconds, duration: range.duration.seconds,
                           inspected: job.summary.frames, dropped: job.summary.video?.droppedFrames ?? 0)
    }
    filtered(through: range.start)
    var pending = try readFrame()
    let origin = pending.map(CMSampleBufferGetPresentationTimeStamp) ?? range.start
    var sourceIndex = 0
    while let sample = pending {
        try job.checkCancellation()
        pending = try readFrame()
        sourceIndex += 1
        job.summary.video?.sourceFrames = sourceIndex
        let start = CMSampleBufferGetPresentationTimeStamp(sample)
        let end = pending.map(CMSampleBufferGetPresentationTimeStamp) ?? range.end
        guard start.isNumeric, end.isNumeric, start < end else {
            throw FilterError.message("Video presentation times must increase.")
        }
        guard let time = capped ? videoTick(start: start, end: end, origin: origin) : start else {
            job.summary.video?.droppedFrames += 1
            filtered(through: end)
            continue
        }
        try autoreleasepool {
            let original = try raster(sample)
            let thumb = try job.time("Decode analysis raster") { try scaled(original, edge: 1024) }
            let painted = try job.frame(thumb, size: original.extent.size, time: start.seconds,
                                        sourceFrame: sourceIndex, outputTime: time.seconds) { original }
            if encoder == nil && (capped || painted != nil) {
                let writer = try MovieWriter(url: output, size: original.extent.size, timeScale: timeScale)
                encoder = writer
                // A capped job opens its writer on the first frame. The only
                // possible replay is an uncapped prefix already inspected as clear.
                if !capped && sourceIndex > 1 {
                    let replay = try MovieReader(asset, track)
                    defer { replay.reader.cancelReading() }
                    try job.time("Replay clear video prefix") {
                        progress?.replay(0, total: sourceIndex - 1)
                        for index in 1..<sourceIndex {
                            try job.checkCancellation()
                            try autoreleasepool {
                                guard let prior = try replay.next() else { throw ScanFailure.unsupported }
                                try writer.append(raster(prior), at: CMSampleBufferGetPresentationTimeStamp(prior), job: job)
                            }
                            job.summary.video?.clearFramesReplayed += 1
                            progress?.replay(index, total: sourceIndex - 1)
                        }
                    }
                }
            }
            if let encoder { try job.time("Encode video") { try encoder.append(painted ?? original, at: time, job: job) } }
        }
        filtered(through: end)
    }
    guard job.summary.frames > 0 else { throw FilterError.message("Video track contained no readable frames.") }
    completed = true
    return encoder
}

func movie(_ url: URL, job: Job, originalFile: URL? = nil) async throws -> URL {
    let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    let videos = try await asset.loadTracks(withMediaType: .video)
    guard videos.count == 1 else { throw FilterError.message("A single decodable video track is required. Found \(videos.count).") }
    let track = videos[0], transform = try await track.load(.preferredTransform)
    let range = try await track.load(.timeRange)
    guard range.isValid, range.start.isNumeric, range.duration.isNumeric, range.duration > .zero else {
        throw FilterError.message("The movie has no readable video duration.")
    }
    let nominal = Double((try? await track.load(.nominalFrameRate)) ?? 0)
    let sourceScale = max(1, try await track.load(.naturalTimeScale))
    let timeScale = sourceScale % 30 == 0 || sourceScale > Int32.max / 30 ? sourceScale : sourceScale * 30
    let nominalFPS = nominal.isFinite && nominal > 0 ? nominal : nil
    job.summary.video = VideoMetrics(nominalFPS: nominalFPS, durationSeconds: range.duration.seconds)
    let silent = job.folder.appendingPathComponent("video.mov")
    let scanned = try await job.onMediaQueue {
        try filterFrames(asset, track: track, range: range, transform: transform, timeScale: timeScale,
                         nominalFPS: nominalFPS, output: silent, job: job)
    }
    guard let encoder = scanned else { return originalFile ?? url }
    defer { if encoder.writer.status == .writing { encoder.writer.cancelWriting() } }
    try Task.checkCancellation()
    let progress = job.movieProgress
    progress?.stage(.encoding)
    encoder.writer.endSession(atSourceTime: range.end)
    encoder.input.markAsFinished()
    let finishStart = clockMS()
    await encoder.writer.finishWriting()
    job.summary.stages.append(Measurement(stage: "Finish video encoder", ms: clockMS() - finishStart))
    guard encoder.writer.status == .completed else { throw encoder.writer.error ?? ScanFailure.unsupported }
    try Task.checkCancellation()
    let audio = try await asset.loadTracks(withMediaType:.audio)
    if audio.isEmpty { return silent }
    let composition = AVMutableComposition(), rendered = AVURLAsset(url:silent)
    guard let result = try await rendered.loadTracks(withMediaType:.video).first,
          let video = composition.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid) else { throw ScanFailure.unsupported }
    let videoRange = try await result.load(.timeRange)
    try video.insertTimeRange(videoRange,of:result,at:videoRange.start)
    for a in audio {
        let r = try await a.load(.timeRange)
        guard let dst = composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else { throw ScanFailure.unsupported }
        try dst.insertTimeRange(r,of:a,at:r.start)
    }
    let out = job.folder.appendingPathComponent("filtered.mov")
    guard let session = AVAssetExportSession(asset:composition,presetName:AVAssetExportPresetPassthrough) else { throw ScanFailure.unsupported }
    session.outputURL = out; session.outputFileType = .mov
    let start = clockMS()
    progress?.stage(.audio, fraction: 0)
    let monitor = progress.map { tracker in
        Task {
            while !Task.isCancelled {
                tracker.stage(.audio, fraction: Double(session.progress))
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }
    await withTaskCancellationHandler {
        await session.export()
    } onCancel: { session.cancelExport() }
    monitor?.cancel()
    await monitor?.value
    try Task.checkCancellation()
    guard session.status == .completed else { throw session.error ?? ScanFailure.unsupported }
    job.summary.stages.append(Measurement(stage:"Mux audio tracks",ms:clockMS()-start))
    return out
}
