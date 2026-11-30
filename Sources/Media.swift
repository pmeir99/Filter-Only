import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

private func properties(_ s: CGImageSource, _ i: Int) -> [String: Any] {
    CGImageSourceCopyPropertiesAtIndex(s, i, nil) as? [String: Any] ?? [:]
}
func animationTiming(_ props: [String: Any]) -> [String: Any]? {
    for key in ["{GIF}", "{PNG}", "{WebP}", "{HEICS}", "{HEIF}"] {
        if let values = props[key] as? [String: Any] { return values }
    }
    return nil
}
// GIF's positive Netscape count is the number of repeats after its first
// play. APNG and WebP store total plays. Zero means repeat indefinitely.
func animationPasses(at url: URL, global: [String: Any]) -> Int {
    if let encoded = encodedAnimationPasses(at: url) { return encoded }
    guard let count = animationTiming(global)?["LoopCount"] as? Int else { return 1 }
    guard count > 0 else { return count == 0 ? 0 : 1 }
    return global["{GIF}"] != nil ? min(65535, count) + 1 : count
}

func animationFrameDelay(_ props: [String: Any]) -> Double {
    let timing = animationTiming(props)
    let raw = (timing?["UnclampedDelayTime"] ?? timing?["DelayTime"]) as? Double
    return raw.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0.1
}

private func imageAt(_ src: CGImageSource, _ i: Int) throws -> CIImage {
    guard let image = CGImageSourceCreateImageAtIndex(src, i, nil) else { throw FilterError.message("Cannot decode image \(i+1).") }
    let o = properties(src,i)[kCGImagePropertyOrientation as String] as? Int32 ?? 1
    return CIImage(cgImage: image).oriented(forExifOrientation: o)
}

func rasters(_ url: URL, job: Job, original: URL) throws -> URL {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let id = CGImageSourceGetType(src) as String? else {
        throw FilterError.message("Image I/O could not identify a supported visual format.")
    }
    let count = CGImageSourceGetCount(src)
    guard count > 0 else { throw FilterError.message("The image has no decodable frames.") }
    if job.summary.inputType.isEmpty { job.summary.inputType = id }
    let multi = count > 1
    let animated = multi && (id.lowercased().contains("gif") || id.lowercased().contains("webp")
        || id.lowercased().contains("heics") || (animationTiming(properties(src,0))?["DelayTime"] != nil)
        || (id == UTType.png.identifier && multi))
    let type = multi && !animated ? UTType.tiff : UTType.png
    let output = job.folder.appendingPathComponent("filtered." + (type == .tiff ? "tiff" : (animated ? "apng" : "png")))
    var destination: CGImageDestination?, position = 0.0
    let global = CGImageSourceCopyProperties(src,nil) as? [String: Any] ?? [:]
    func append(_ i: Int, _ painted: CIImage?) throws {
        let frame = try painted ?? imageAt(src, i)
        var p = [String: Any]()
        if animated {
            let delay = animationFrameDelay(properties(src,i))
            p[kCGImagePropertyPNGDictionary as String] = [kCGImagePropertyAPNGDelayTime as String: delay,
                                                         kCGImagePropertyAPNGUnclampedDelayTime as String: delay]
        }
        CGImageDestinationAddImage(destination!, try cg(frame), p as CFDictionary)
    }
    for index in 0..<count {
        try job.checkCancellation()
        try autoreleasepool {
            let p = properties(src,index)
            let w = p[kCGImagePropertyPixelWidth as String] as? Int ?? 0, h = p[kCGImagePropertyPixelHeight as String] as? Int ?? 0
            try validateSize(w,h)
            let rotated = (5...8).contains(p[kCGImagePropertyOrientation as String] as? Int ?? 1)
            let size = CGSize(width: rotated ? h : w, height: rotated ? w : h)
            let thumb = try job.time("Decode analysis raster") { () throws -> CGImage in
                guard let img = CGImageSourceCreateThumbnailAtIndex(src,index,[
                    kCGImageSourceCreateThumbnailFromImageAlways:true, kCGImageSourceCreateThumbnailWithTransform:true,
                    kCGImageSourceThumbnailMaxPixelSize:min(1024,max(w,h))] as CFDictionary),
                      CGImageSourceGetStatusAtIndex(src,index) == .statusComplete else {
                    throw FilterError.message("Frame \(index+1) is incomplete or unreadable.")
                }
                return img
            }
            let painted = try job.frame(thumb, size: size, time: animated ? position : nil) { try imageAt(src,index) }
            if destination == nil && painted != nil {
                guard let writer = CGImageDestinationCreateWithURL(output as CFURL, type.identifier as CFString, count, nil) else {
                    throw FilterError.message("Could not open image encoder.")
                }
                destination = writer
                if animated {
                    let loops = animationPasses(at: url, global: global)
                    CGImageDestinationSetProperties(writer, [kCGImagePropertyPNGDictionary:[kCGImagePropertyAPNGLoopCount:loops]] as CFDictionary)
                }
                try job.time("Render and encode") { for prior in 0..<index { try append(prior,nil) } }
            }
            if destination != nil { try job.time("Render and encode") { try append(index,painted) } }
            position += animationFrameDelay(p)
        }
    }
    if let destination {
        guard job.time("Finalize encoder", { CGImageDestinationFinalize(destination) }) else { throw FilterError.message("Image encoding failed.") }
        return output
    }
    return original
}

func pdf(_ url: URL, job: Job) throws -> URL {
    job.summary.inputType = "PDF"
    guard let doc = CGPDFDocument(url as CFURL), doc.isUnlocked, doc.numberOfPages > 0 else {
        throw FilterError.message("Cannot open this PDF. Check its password and pages.")
    }
    func has(_ dictionary: CGPDFDictionaryRef?, _ key: String) -> Bool {
        guard let dictionary else { return false }
        var value: CGPDFObjectRef?
        return CGPDFDictionaryGetObject(dictionary,key,&value)
    }
    if ["AcroForm","OCProperties","OpenAction","AA"].contains(where:{ has(doc.catalog, $0) }) {
        throw FilterError.message("Interactive or layered PDFs need a flattened copy.")
    }
    func page(_ i: Int, scale: CGFloat) throws -> (CGImage, CGRect) {
        guard let p = doc.page(at: i) else { throw ScanFailure.unsupported }
        var ann: CGPDFArrayRef?
        if let dict = p.dictionary, CGPDFDictionaryGetArray(dict,"Annots",&ann), let ann, CGPDFArrayGetCount(ann) > 0 {
            throw FilterError.message("Page \(i) has annotations. Import a flattened copy.")
        }
        let b = p.getBoxRect(.cropBox)
        let swapped = abs(p.rotationAngle) % 180 == 90
        let media = CGRect(origin: .zero, size: swapped ? CGSize(width:b.height,height:b.width) : b.size)
        let factor = min(scale, scale == 1 ? 1024/max(media.width,media.height) : scale)
        let dw = (media.width*factor).rounded(.up), dh = (media.height*factor).rounded(.up)
        guard dw.isFinite, dh.isFinite, dw > 0, dh > 0, dw <= 80_000_000, dh <= 80_000_000 else { throw ScanFailure.unsupported }
        let w = Int(dw), h = Int(dh); try validateSize(w,h)
        guard let canvas = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:rgb,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { throw ScanFailure.unsupported }
        let area = CGRect(x:0,y:0,width:w,height:h)
        canvas.setFillColor(gray:1,alpha:1); canvas.fill(area)
        canvas.concatenate(p.getDrawingTransform(.cropBox,rect:area,rotate:0,preserveAspectRatio:true)); canvas.drawPDFPage(p)
        guard let image = canvas.makeImage() else { throw ScanFailure.unsupported }
        return (image,media)
    }
    let output = job.folder.appendingPathComponent("filtered.pdf")
    var writer: CGContext?
    func append(_ i: Int, _ painted: CIImage?, _ media: CGRect) throws {
        var media = media
        let box = Data(bytes:&media,count:MemoryLayout<CGRect>.size)
        writer!.beginPDFPage([kCGPDFContextMediaBox: box] as CFDictionary)
        let image = try painted.map { try cg($0) } ?? page(i,scale:2).0
        writer!.draw(image,in:media); writer!.endPDFPage()
    }
    for i in 1...doc.numberOfPages {
        try job.checkCancellation()
        try autoreleasepool {
            let (thumb,media) = try job.time("Rasterize PDF page") { try page(i,scale:1) }
            let paint = try job.frame(thumb,size:CGSize(width:ceil(media.width*2),height:ceil(media.height*2))) { CIImage(cgImage:try page(i,scale:2).0) }
            if paint != nil && writer == nil {
                var box = media
                guard let ctx = CGContext(output as CFURL, mediaBox:&box, nil) else { throw ScanFailure.unsupported }
                writer = ctx
                for j in 1..<i { try autoreleasepool { let (_, b) = try page(j,scale:1); try append(j,nil,b) } }
            }
            if writer != nil { try job.time("Render and encode PDF") { try append(i,paint,media) } }
        }
    }
    if let writer { writer.closePDF(); return output }
    return url
}
