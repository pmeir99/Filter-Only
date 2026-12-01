import CoreImage
import Foundation

/// Average repeating detail before asking a detector to read the larger forms.
func artworkView(_ image: CGImage) throws -> CGImage {
    let input = CIImage(cgImage: image), edge = max(input.extent.width, input.extent.height)
    let scale = min(1, 128 / edge)
    let smooth = input.clampedToExtent().applyingGaussianBlur(sigma: max(0.6, edge / 230)).cropped(to: input.extent)
    return try cg(smooth.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey:scale, kCIInputAspectRatioKey:1]))
}

func illustratedFaces(_ image: CGImage) throws -> [PersonAnchor] {
    var scale = min(1.5, 288 / Double(max(image.width, image.height)))
    var clusters: [(box: CGRect, votes: Int)] = []
    let gray = CGColorSpaceCreateDeviceGray()
    while true {
        let w = Int(Double(image.width)*scale), h = Int(Double(image.height)*scale)
        if min(w,h) < 24 { break }
        var pixels = [UInt8](repeating: 0, count: w*h)
        var points = [Int32](repeating: 0, count: 1024)
        let count: Int = try pixels.withUnsafeMutableBytes { bytes in
            guard let ctx = CGContext(data: bytes.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,space:gray,bitmapInfo:CGImageAlphaInfo.none.rawValue) else { throw ScanFailure.unsupported }
            ctx.interpolationQuality = .medium
            ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
            return Int(animeWindows(bytes.bindMemory(to: UInt8.self).baseAddress,Int32(w),Int32(h),&points,512))
        }
        for i in 0..<count {
            let box = CGRect(x: CGFloat(points[2*i])/CGFloat(w), y: 1-(CGFloat(points[2*i+1])+24)/CGFloat(h), width: 24/CGFloat(w), height: 24/CGFloat(h))
            if let n = clusters.firstIndex(where: { cluster in
                let a = cluster.box.intersection(box)
                return !a.isNull && a.width*a.height > 0.55 * max(box.width*box.height, cluster.box.width*cluster.box.height)
            }) {
                let nVotes = CGFloat(clusters[n].votes), old = clusters[n].box
                clusters[n].box = CGRect(x:(old.minX*nVotes+box.minX)/(nVotes+1),y:(old.minY*nVotes+box.minY)/(nVotes+1),
                                         width:(old.width*nVotes+box.width)/(nVotes+1),height:(old.height*nVotes+box.height)/(nVotes+1))
                clusters[n].votes += 1
            } else { clusters.append((box,1)) }
        }
        scale /= 1.23
    }
    return clusters.filter { $0.votes >= 4 }.map { PersonAnchor(box: $0.box, isFace: true) }
}

func recoverArtwork(_ image: CGImage, settings: Settings, policy: Policy, trace: ScanTimings, route: ImageRoute? = nil) throws -> (ConfirmedPeople?, String) {
    let simplified = try artworkView(image)
    // Use a separate recorder because a cached YuNet result belongs to the original raster.
    func drawnFaces() throws -> [PersonAnchor] {
        try ScanTimings.measure("Illustrated face LBP") { try illustratedFaces(image) }
    }
    func texturedFaces() throws -> [PersonAnchor] {
        try FaceBoxes.detect(simplified, trace: ScanTimings())
    }
    var faces: [PersonAnchor]
    switch route {
    case .texture:
        faces = try texturedFaces()
        if faces.isEmpty { faces = try drawnFaces() }
    case .drawing:
        faces = try drawnFaces()
        if faces.isEmpty { faces = try texturedFaces() }
    default:
        faces = try texturedFaces() + drawnFaces()
    }
    guard !faces.isEmpty else { return (nil, "No confirmed artwork faces") }
    var mattes = [SelectedMatte]()
    if !settings.skinOnly {
        let body = try selectPeople(SemanticPeople.mask(simplified), anchors: faces)
        if !body.regions.isEmpty { mattes.append(body) }
    }
    if settings.target != .people, let skin = try skin(simplified, policy: policy, trace: trace, refineEdges: settings.skinOnly) {
        let bodyRegions = mattes.flatMap(\.regions)
        let evidence = bodyRegions + faces.map(\.box)
        let indices = skin.matte.regions.indices.filter { i in
            let region = skin.matte.regions[i]
            return evidence.contains { let overlap = $0.intersection(region)
                return !overlap.isNull && overlap.width*overlap.height >= 0.15 * min(region.width*region.height,$0.width*$0.height)
            }
        }
        if let matte = skin.retaining(indices) { mattes.append(matte) }
    }
    let boxes = faces.map(\.box)
    for box in boxes { trace.findings.append(Finding("Artwork face", nil, box)) }
    // A confirmed drawn or mosaic face is itself an exposed-face fallback.
    return (ConfirmedPeople(mattes: mattes, faces: boxes), "Artwork recovery · \(faces.count) faces, \(mattes.count) regional mattes")
}
