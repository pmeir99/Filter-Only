import CoreImage
import CoreML
import Foundation
import Vision

func bundledModel(_ name: String) -> SharedModel<VNCoreMLModel>? {
    let resources = Bundle.main.resourceURL!
    let configuration = MLModelConfiguration()
    configuration.computeUnits = .all
    guard let compiled = try? MLModel(contentsOf:resources.appendingPathComponent(name+".mlmodelc"),
                                      configuration:configuration) else { return nil }
    return try? SharedModel(VNCoreMLModel(for:compiled))
}

let objectDetector = bundledModel("YOLOv3Int8LUT")

enum SemanticPeople {
    private static let model = bundledModel("DeepLabV3FP16")

    static func requireModel() throws {
        guard model != nil else { throw ScanFailure.unsupported }
    }

    static func mask(_ image: CGImage) throws -> CVPixelBuffer {
        guard let model else { throw ScanFailure.unsupported }
        let request = try model.use { instance in
            let request = VNCoreMLRequest(model: instance)
            request.imageCropAndScaleOption = .scaleFill
            try ScanTimings.measure("DeepLabV3 FP16") { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) }
            return request
        }
        guard let result = request.results?.first as? VNCoreMLFeatureValueObservation,
              let labels = result.featureValue.multiArrayValue,
              labels.shape.count >= 2, labels.shape.dropLast(2).allSatisfy({ $0.intValue == 1 }) else {
            throw ScanFailure.unsupported
        }
        let dims = labels.shape.suffix(2).map(\.intValue)
        let steps = labels.strides.suffix(2).map(\.intValue)
        let h = dims[0], w = dims[1]
        guard w>0, h>0, w<=1024, h<=1024 else { throw ScanFailure.unsupported }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil,w,h,kCVPixelFormatType_OneComponent8,nil,&buffer)==kCVReturnSuccess,
              let buffer else { throw ScanFailure.unsupported }
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw ScanFailure.unsupported }
        guard let destination = CVPixelBufferGetBaseAddress(buffer) else {
            CVPixelBufferUnlockBaseAddress(buffer, [])
            throw ScanFailure.unsupported
        }
        let output = destination.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        func copyLabels<T: BinaryInteger>(_ input: UnsafePointer<T>) {
            for y in 0..<h {
                for x in 0..<w {
                    let person = input[y*steps[0]+x*steps[1]] == 15
                    output[y*stride+x] = person ? 255 : 0
                }
            }
        }
        if labels.dataType == .int32 {
            copyLabels(UnsafePointer(labels.dataPointer.assumingMemoryBound(to: Int32.self)))
        } else {
            for y in 0..<h {
                for x in 0..<w {
                    let person = labels[y*steps[0]+x*steps[1]].intValue == 15
                    output[y*stride+x] = person ? 255 : 0
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }
}

func visionMatte(_ image: CGImage, quality: VNGeneratePersonSegmentationRequest.QualityLevel = .balanced) throws -> CVPixelBuffer {
    let request = VNGeneratePersonSegmentationRequest()
    request.qualityLevel = quality
    request.outputPixelFormat = kCVPixelFormatType_OneComponent8
    try ScanTimings.measure("Vision person segmentation r\(request.revision) · \(quality)") { try VNImageRequestHandler(cgImage:image, options:[:]).perform([request]) }
    guard let buffer = request.results?.first?.pixelBuffer else { throw ScanFailure.unsupported }
    return buffer
}

func recognitionRaster(_ image: CGImage) throws -> CGImage {
    let factor = max(1, 512 / CGFloat(max(image.width,image.height)))
    let width = max(1, Int(CGFloat(image.width)*factor)), height = max(1, Int(CGFloat(image.height)*factor))
    guard let canvas = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,
                                 space:rgb,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { throw ScanFailure.unsupported }
    let extent = CGRect(x:0,y:0,width:width,height:height)
    canvas.setFillColor(gray:0.5,alpha:1)
    canvas.fill(extent)
    canvas.interpolationQuality = .high
    canvas.draw(image,in:extent)
    guard let opaque = canvas.makeImage() else { throw ScanFailure.unsupported }
    return opaque
}

func objectPeople(_ image: CGImage) throws -> [PersonAnchor] {
    guard let objectDetector else { throw ScanFailure.unsupported }
    let objects = try objectDetector.use { instance in
        let request = VNCoreMLRequest(model: instance)
        request.imageCropAndScaleOption = .scaleFit
        try ScanTimings.measure("YOLOv3 INT8 LUT") { try VNImageRequestHandler(cgImage:image,options:[:]).perform([request]) }
        return request
    }
    return (objects.results as? [VNRecognizedObjectObservation] ?? []).compactMap { object in
        guard let label = object.labels.first, label.identifier == "person", label.confidence >= 0.35 else { return nil }
        return PersonAnchor(box:object.boundingBox,isFace:false,objectScore:label.confidence)
    }
}

func nativeFaces(_ image: CGImage) throws -> [PersonAnchor] {
    let faces = VNDetectFaceRectanglesRequest()
    try ScanTimings.measure("Vision face r\(faces.revision)") {
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([faces])
    }
    return (faces.results ?? []).filter { $0.confidence >= 0.72 }.map { PersonAnchor(box: $0.boundingBox, isFace: true) }
}

func nativePeople(_ opaque: CGImage, paddedRetry: Bool) throws -> [PersonAnchor] {
    let width = opaque.width, height = opaque.height
    let extent = CGRect(x:0,y:0,width:width,height:height)
    let bodies = VNDetectHumanRectanglesRequest()
    bodies.upperBodyOnly = false
    let faces = VNDetectFaceRectanglesRequest()
    try ScanTimings.measure("Vision body r\(bodies.revision) + face r\(faces.revision) (batched)") { try VNImageRequestHandler(cgImage:opaque,options:[:]).perform([bodies,faces]) }
    var anchors = (bodies.results ?? []).filter { $0.confidence >= 0.60 }
        .map { PersonAnchor(box:$0.boundingBox,isFace:false) }
    anchors += (faces.results ?? []).filter { $0.confidence >= 0.72 }
        .map { PersonAnchor(box:$0.boundingBox,isFace:true) }
    if anchors.isEmpty && paddedRetry {
        let border = CGFloat(max(width,height))/4
        let frame = extent.insetBy(dx:-border,dy:-border)
        let framed = CIImage(cgImage:opaque).composited(over:CIImage(color:CIColor(red:0.5,green:0.5,blue:0.5))).cropped(to:frame)
        if let padded = context.createCGImage(framed,from:frame) {
            let retry = VNDetectFaceRectanglesRequest()
            try ScanTimings.measure("Vision face r\(retry.revision) padded retry") { try VNImageRequestHandler(cgImage:padded,options:[:]).perform([retry]) }
            for face in retry.results ?? [] where face.confidence >= 0.72 {
                let box = face.boundingBox
                let mapped = CGRect(x:(box.minX*frame.width-border)/extent.width,
                    y:(box.minY*frame.height-border)/extent.height,
                    width:box.width*frame.width/extent.width,height:box.height*frame.height/extent.height)
                    .intersection(CGRect(x:0,y:0,width:1,height:1))
                if !mapped.isEmpty { anchors.append(PersonAnchor(box:mapped,isFace:true)) }
            }
        }
    }
    return anchors
}

func sameLocation(_ a: PersonAnchor, _ b: PersonAnchor) -> Bool {
    guard a.isFace == b.isFace else { return false }
    let overlap = a.box.intersection(b.box)
    guard !overlap.isEmpty else { return false }
    let intersection = overlap.width*overlap.height
    return intersection > 0.6 * min(a.box.width*a.box.height,b.box.width*b.box.height)
}

// Confirm small landmark faces that were missed by the full-frame body
// detector. Only examine overlapping crops containing an unresolved face.
// At most four small model runs are shared by all the faces in one image.
func confirmFaces(_ candidates: [Int], anchors: [PersonAnchor], image: CGImage) throws -> Set<Int> {
    var resolved = Set<Int>()
    for y in [0.0,0.36] {
        for x in [0.0,0.36] {
            let frame = CGRect(x:x,y:y,width:0.64,height:0.64)
            let nearby = candidates.filter { !resolved.contains($0) && frame.contains(anchors[$0].box) }
            guard !nearby.isEmpty else { continue }
            let pixels = PersonAnchor(box:frame,isFace:false).inPixels(image.width,image.height)
            guard let crop = image.cropping(to:pixels) else { continue }
            let boxes = try objectPeople(recognitionRaster(crop)).filter { ($0.objectScore ?? 0) >= 0.65 }
            let actual = CGRect(x:pixels.minX/CGFloat(image.width),y:1-pixels.maxY/CGFloat(image.height),
                                width:pixels.width/CGFloat(image.width),height:pixels.height/CGFloat(image.height))
            for index in nearby {
                let face = anchors[index].box
                let local = CGRect(x:(face.minX-actual.minX)/actual.width,y:(face.minY-actual.minY)/actual.height,
                                   width:face.width/actual.width,height:face.height/actual.height)
                if boxes.contains(where:{ candidate in
                    let overlap = candidate.box.intersection(local)
                    return !overlap.isEmpty && overlap.width*overlap.height >= 0.60*local.width*local.height
                }) { resolved.insert(index) }
            }
        }
    }
    return resolved
}

func hands(_ image: CGImage) throws -> [PersonAnchor] {
    let request = VNDetectHumanHandPoseRequest()
    request.maximumHandCount = 4
    try ScanTimings.measure("Vision hand pose r\(request.revision)") { try VNImageRequestHandler(cgImage:image,options:[:]).perform([request]) }
    return try (request.results ?? []).compactMap { observation in
        let joints = try observation.recognizedPoints(.all)
        guard let wrist = joints[.wrist], wrist.confidence >= 0.4 else { return nil }
        let tips: [VNHumanHandPoseObservation.JointName] = [.thumbTip,.indexTip,.middleTip,.ringTip,.littleTip]
        guard tips.filter({ (joints[$0]?.confidence ?? 0) >= 0.4 }).count >= 2 else { return nil }
        let points = joints.values.filter { $0.confidence >= 0.4 }.map(\.location)
        guard points.count >= 7, let x0 = points.map(\.x).min(), let x1 = points.map(\.x).max(),
              let y0 = points.map(\.y).min(), let y1 = points.map(\.y).max(), x1>x0, y1>y0 else { return nil }
        let box = CGRect(x:x0,y:y0,width:x1-x0,height:y1-y0)
        return PersonAnchor(box:box,isFace:false,hand:true)
    }
}

// Give a small or seated subject its own analysis scale. Candidates still need
// person pixels inside the detected location. Geometry stays in source coordinates.
func rescue(_ anchor: PersonAnchor, in image: CGImage) throws -> SelectedMatte? {
    let width = image.width, height = image.height
    let box = anchor.inPixels(width,height)
    guard !box.isEmpty else { return nil }
    let extraX = box.width * (anchor.isFace ? 0.8 : 0.16)
    let extraY = box.height * (anchor.isFace ? 0.7 : 0.16)
    var crop = box.insetBy(dx:-extraX,dy:-extraY)
    if anchor.isFace { crop.size.height += 2*box.height }
    crop = crop.integral.intersection(CGRect(x:0,y:0,width:width,height:height))
    guard crop.width >= 3, crop.height >= 3, let cutout = image.cropping(to:crop) else { return nil }
    let frame = CGRect(x:crop.minX/CGFloat(width), y:1-crop.maxY/CGFloat(height),
                       width:crop.width/CGFloat(width), height:crop.height/CGFloat(height))
    let local = CGRect(x:(anchor.box.minX-frame.minX)/frame.width, y:(anchor.box.minY-frame.minY)/frame.height,
                       width:anchor.box.width/frame.width,height:anchor.box.height/frame.height)
    var selection = try selectPeople(SemanticPeople.mask(cutout),anchors:[PersonAnchor(box:local,isFace:anchor.isFace,objectScore:anchor.objectScore,landmarks:anchor.landmarks,hand:anchor.hand)])
    guard selection.image != nil else { return nil }
    selection.frame = frame
    selection.regions = selection.regions.map {
        CGRect(x:frame.minX+$0.minX*frame.width,y:frame.minY+$0.minY*frame.height,
               width:$0.width*frame.width,height:$0.height*frame.height)
    }
    return selection
}

struct ConfirmedPeople {
    let mattes: [SelectedMatte]
    let faces: [CGRect]
}

func recognize(_ thumb: CGImage, longestEdge: Int, settings env: [String:String], trace: ScanTimings) throws -> ConfirmedPeople? {
    trace.next("localization")
    let small = longestEdge <= 256
    let raster = try recognitionRaster(thumb)
    var anchors = try nativePeople(raster,paddedRetry:longestEdge<=96)
    trace.next("faceLandmarks")
    anchors += try FaceBoxes.detect(thumb)
    trace.next("objectDetection")
    anchors += try objectPeople(raster)
    // With no anchors, only a hand can change a clear result. For tiny artwork
    // a negative hand check avoids generating and traversing a 513-pixel matte.
    // Keep the original confirmation path when a hand is present or unavailable.
    var earlyHands: [PersonAnchor]?
    if longestEdge <= 64 && anchors.isEmpty {
        trace.next("handProbe")
        earlyHands = try? hands(raster)
        if earlyHands?.isEmpty == true {
            try SemanticPeople.requireModel()
            trace.recognition = "No corresponding person detection"
            return nil
        }
    }
    trace.next("segmentation")
    let primary = small ? try SemanticPeople.mask(thumb) : try visionMatte(thumb)
    trace.next("confirmation")
    var first = try selectPeople(primary,anchors:anchors)
    if first.unconfirmedRegions > 0 || first.regions.isEmpty && !anchors.isEmpty {
        trace.next("handPose")
        let partial = try earlyHands ?? hands(raster)
        if !partial.isEmpty {
            anchors += partial
            first = try selectPeople(primary,anchors:anchors)
        }
    }
    guard !anchors.isEmpty else {
        trace.recognition = "No corresponding person detection"
        return nil
    }
    var confirmed = first.confirmed
    var mattes = [first]
    let missing = anchors.indices.filter { !confirmed.contains($0) }
    let outstanding = missing.map { anchors[$0] }
    let extend = env["FILTER_SHAPE"] != "Rectangle" && first.clipped != nil
    if !outstanding.isEmpty || extend {
        // Rescue a missing person using a different segmenter. A detector box
        // alone never authorizes painting unclassified pixels inside that box.
        trace.next("fallback")
        let alternate = small ? try visionMatte(raster,quality:.accurate) : try SemanticPeople.mask(thumb)
        // A person's arm, lower body or clothing may extend beyond a detector
        // box. Restore those attached pixels only where both segmenters agree.
        if extend, let clipped = first.clipped {
            let support = CIImage(cvPixelBuffer:alternate,options:[.colorSpace:NSNull()])
            let aligned = support.transformed(by:CGAffineTransform(scaleX:clipped.extent.width/support.extent.width,
                                                                     y:clipped.extent.height/support.extent.height))
                .applyingFilter("CIColorThreshold",parameters:["inputThreshold":0.5])
            let overlap = clipped.applyingFilter("CIMinimumCompositing",parameters:[kCIInputBackgroundImageKey:aligned])
            mattes.append(SelectedMatte(image:overlap))
        }
        if !outstanding.isEmpty {
            let second = try selectPeople(alternate,anchors:outstanding)
            mattes.append(second)
            confirmed.formUnion(second.confirmed.map { missing[$0] })
            let remaining = outstanding.indices.filter { !second.confirmed.contains($0) && (outstanding[$0].objectScore ?? 1) >= 0.7 }
                .sorted { outstanding[$0].isFace && !outstanding[$1].isFace }
            for index in remaining.prefix(6) {
                if let recovered = try rescue(outstanding[index],in:thumb) {
                    mattes.append(recovered)
                    confirmed.insert(missing[index])
                }
            }
        }
    }
    // A verified face can contain a hole in either segmenter (babies, shadows
    // and tightly cropped heads). Fill only its local oval, and only with a
    // second source of evidence in the same location.
    var supportingFaces = Set<Int>()
    var unresolvedFaces = [Int]()
    for index in anchors.indices where anchors[index].landmarks {
        let face = anchors[index].box
        let center = CGPoint(x:face.midX,y:face.midY)
        if confirmed.contains(index) || anchors.contains(where:{ !$0.landmarks && !$0.hand && $0.box.contains(center) }) {
            supportingFaces.insert(index)
        } else { unresolvedFaces.append(index) }
    }
    if !unresolvedFaces.isEmpty {
        trace.next("faceConfirmation")
        supportingFaces.formUnion(try confirmFaces(unresolvedFaces,anchors:anchors,image:thumb))
    }
    let faceOvals = supportingFaces.map { anchors[$0].box }
    if trace.collectPersonDetails {
        trace.referenceFaces = anchors.filter(\.isFace).map(\.box)
        trace.referenceBodies = confirmed.sorted().filter { !anchors[$0].isFace && !anchors[$0].hand }.map { anchors[$0].box }
        trace.referenceStandaloneFaces = confirmed.sorted().filter { anchors[$0].isFace }.map { anchors[$0].box }
    }
    let regions = mattes.reduce(0) { $0 + $1.regions.count } + faceOvals.count
    let faces = anchors.filter(\.isFace).count
    let objects = anchors.filter { $0.objectScore != nil }.count
    let handCount = anchors.filter(\.hand).count
    trace.recognition = "\(regions) confirmed regions · \(anchors.count-faces-objects-handCount) Vision bodies, \(faces) faces, \(handCount) hands, \(objects) object-model person detections"
    trace.findings += anchors.map { a in
        Finding(a.hand ? "hand anchor" : a.isFace ? "face anchor" : "person anchor", a.objectScore.map(Double.init), a.box)
    }
    return regions > 0 ? ConfirmedPeople(mattes:mattes,faces:faceOvals) : nil
}
