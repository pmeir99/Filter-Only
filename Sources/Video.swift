import AVFoundation
import CoreImage

private final class MovieReader {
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
    init(url: URL, size: CGSize) throws {
        width = (Int(size.width)+1)/2*2; height = (Int(size.height)+1)/2*2
        writer = try AVAssetWriter(outputURL:url,fileType:.mov)
        input = AVAssetWriterInput(mediaType:.video, outputSettings:[
            AVVideoCodecKey:AVVideoCodecType.h264, AVVideoWidthKey:width, AVVideoHeightKey:height])
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input, sourcePixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String:width,
            kCVPixelBufferHeightKey as String:height, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String:Any]])
        guard writer.canAdd(input) else { throw ScanFailure.unsupported }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ScanFailure.unsupported }
        writer.startSession(atSourceTime:.zero)
    }
    func append(_ image: CIImage, at t: CMTime) throws {
        let deadline = clockMS()+30_000
        while !input.isReadyForMoreMediaData {
            try Task.checkCancellation()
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
func movie(_ url: URL, job: Job) async throws -> URL {
    job.summary.inputType = "Video / " + url.pathExtension.uppercased()
    let asset = AVURLAsset(url:url)
    let videos = try await asset.loadTracks(withMediaType:.video)
    guard videos.count == 1 else { throw FilterError.message("A single decodable video track is required. Found \(videos.count).") }
    let track = videos[0], transform = try await track.load(.preferredTransform)
    let range = try await track.load(.timeRange)
    let linear = CGAffineTransform(a:transform.a,b:-transform.b,c:-transform.c,d:transform.d,tx:0,ty:0)
    func raster(_ sample: CMSampleBuffer) throws -> CIImage {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { throw ScanFailure.unsupported }
        try validateSize(CVPixelBufferGetWidth(buffer),CVPixelBufferGetHeight(buffer))
        let img = CIImage(cvPixelBuffer:buffer).transformed(by:linear)
        return img.transformed(by:CGAffineTransform(translationX:-img.extent.minX,y:-img.extent.minY))
    }
    let reader = try MovieReader(asset,track)
    let silent = job.folder.appendingPathComponent("video.mov")
    var encoder: MovieWriter?
    defer { if encoder?.writer.status == .writing { encoder?.writer.cancelWriting() }; reader.reader.cancelReading() }
    while let sample = try reader.next() {
        try Task.checkCancellation()
        try autoreleasepool {
            let t = CMSampleBufferGetPresentationTimeStamp(sample)
            let original = try raster(sample)
            let thumb = try job.time("Decode analysis raster") { try scaled(original,edge:1024) }
            let painted = try job.frame(thumb,size:original.extent.size,time:t.seconds) { original }
            if encoder == nil && painted != nil {
                encoder = try MovieWriter(url:silent,size:original.extent.size)
                if job.summary.frames > 1 {
                    let replay = try MovieReader(asset,track); defer { replay.reader.cancelReading() }
                    for _ in 1..<job.summary.frames {
                        try autoreleasepool {
                            guard let prior = try replay.next() else { throw ScanFailure.unsupported }
                            try job.time("Encode video") { try encoder!.append(raster(prior),at:CMSampleBufferGetPresentationTimeStamp(prior)) }
                        }
                    }
                }
            }
            if let encoder { try job.time("Encode video") { try encoder.append(painted ?? original,at:t) } }
        }
    }
    guard job.summary.frames > 0 else { throw FilterError.message("Video track contained no readable frames.") }
    guard let encoder else { return url }
    encoder.writer.endSession(atSourceTime:CMTimeRangeGetEnd(range)); encoder.input.markAsFinished()
    await encoder.writer.finishWriting()
    guard encoder.writer.status == .completed else { throw encoder.writer.error ?? ScanFailure.unsupported }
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
    let start = clockMS(); await session.export()
    guard session.status == .completed else { throw session.error ?? ScanFailure.unsupported }
    job.summary.stages.append(Measurement(stage:"Mux audio tracks",ms:clockMS()-start))
    return out
}
