import Accelerate
import CoreImage
import CoreML
import CoreVideo
import Vision

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CIContext(options: [.cacheIntermediates: false])
let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

/// A gallery can decode and prepare several files at once. Synchronous
/// predictions on the same shared model instance take turns.
final class SharedModel<Model>: @unchecked Sendable {
    private let model: Model
    private let lock = NSLock()
    init(_ model: Model) { self.model = model }
    func use<T>(_ work: (Model) throws -> T) rethrows -> T {
        try lock.withLock { try work(model) }
    }
}

private final class ModelStore: @unchecked Sendable {
    static let shared = ModelStore()
    private var models = [String: SharedModel<MLModel>]()
    private var inputPools = [Int: CVPixelBufferPool]()
    private let modelLock = NSLock(), poolLock = NSLock()

    func inputBuffer(edge: Int) throws -> CVPixelBuffer {
        let pool: CVPixelBufferPool = try poolLock.withLock {
            if let existing = inputPools[edge] { return existing }
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: edge, kCVPixelBufferHeightKey as String: edge,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
            ]
            var created: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &created) == kCVReturnSuccess,
                  let created else { throw ScanFailure.unsupported }
            inputPools[edge] = created
            return created
        }
        var result: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &result) == kCVReturnSuccess,
              let result else { throw ScanFailure.unsupported }
        return result
    }
    func get(_ name: String) throws -> SharedModel<MLModel> {
        modelLock.lock(); defer { modelLock.unlock() }
        if let model = models[name] { return model }
        guard let url = Bundle.main.url(forResource: name, withExtension: "mlmodelc") else {
            throw FilterError.message("Missing compiled model " + name)
        }
        let config = MLModelConfiguration(); config.computeUnits = .all
        let model = try ScanTimings.measure("Load " + name) { SharedModel(try MLModel(contentsOf: url, configuration: config)) }
        models[name] = model
        return model
    }
}

private enum InputOrientation { case upright, mirrored, upsideDown }

/// The drawing rectangle and inverse mapping share the exact same rounded padding.
private func modelInput(_ image: CGImage, edge: Int, letterbox: Bool, orientation: InputOrientation) throws -> (CVPixelBuffer, CGRect) {
    let buffer = try ModelStore.shared.inputBuffer(edge: edge)
    guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw ScanFailure.unsupported }
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    let scale = CGFloat(edge) / CGFloat(max(image.width, image.height))
    let w = letterbox ? max(1, Int((CGFloat(image.width) * scale).rounded())) : edge
    let h = letterbox ? max(1, Int((CGFloat(image.height) * scale).rounded())) : edge
    let left = (edge - w) / 2, top = (edge - h) / 2
    guard let canvas = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: edge, height: edge,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: rgb,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue) else { throw ScanFailure.unsupported }
    canvas.setFillColor(gray: 114.0 / 255.0, alpha: 1); canvas.fill(CGRect(x: 0, y: 0, width: edge, height: edge))
    switch orientation {
    case .upright: break
    case .mirrored:
        canvas.translateBy(x: CGFloat(edge), y: 0)
        canvas.scaleBy(x: -1, y: 1)
    case .upsideDown:
        canvas.translateBy(x: CGFloat(edge), y: CGFloat(edge))
        canvas.scaleBy(x: -1, y: -1)
    }
    canvas.interpolationQuality = .medium
    canvas.draw(image, in: CGRect(x: left, y: edge-top-h, width: w, height: h))
    return (buffer, CGRect(x: left, y: top, width: w, height: h))
}

private func predict(_ image: CGImage, name: String, edge: Int, letterbox: Bool, orientation: InputOrientation = .upright) throws -> (MLFeatureProvider, CGRect) {
    let model = try ModelStore.shared.get(name)
    let (buffer, rect) = try ScanTimings.measure(name + " input") {
        try modelInput(image, edge: edge, letterbox: letterbox, orientation: orientation)
    }
    return (try predict(buffer, name: name, model: model), rect)
}

func predict(_ buffer: CVPixelBuffer, name: String) throws -> MLFeatureProvider {
    try predict(buffer, name: name, model: ModelStore.shared.get(name))
}

private func predict(_ buffer: CVPixelBuffer, name: String, model: SharedModel<MLModel>) throws -> MLFeatureProvider {
    let input = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: buffer)])
    return try model.use { instance in
        try ScanTimings.measure(name + " inference") { try instance.prediction(from: input) }
    }
}

func faceAttributeInput(_ crop: CGImage) throws -> CVPixelBuffer {
    try ScanTimings.measure("FaceAttributes input") {
        try modelInput(crop, edge: 128, letterbox: false, orientation: .upright).0
    }
}

private struct AdultScores {
    let illustrated, explicit, suggestive: Double
    var total: Double { min(1, illustrated + explicit + suggestive) }
}

private func adultScores(_ image: CGImage, orientation: InputOrientation) throws -> AdultScores {
    let (output, _) = try predict(image, name: "AdultContent", edge: 224, letterbox: false, orientation: orientation)
    guard let raw = output.featureValue(for: "probabilities")?.multiArrayValue,
          raw.shape.map(\.intValue) == [1, 5] else {
        throw FilterError.message("Unexpected adult classifier output.")
    }
    let values = (0..<5).map { raw[$0].doubleValue }
    guard values.allSatisfy({ $0.isFinite && (0...1).contains($0) }),
          abs(values.reduce(0, +) - 1) < 0.01 else {
        throw FilterError.message("Invalid adult classifier probabilities.")
    }
    return AdultScores(illustrated: values[1], explicit: values[3], suggestive: values[4])
}

func screenAdultContent(_ image: CGImage, policy: Policy, artwork: Bool = false) throws -> AdultScreening {
    let started = clockMS()
    let primary = try adultScores(image, orientation: .upright)
    let cutoff = policy.adultCutoff
    let review = primary.total < cutoff && primary.total >= cutoff * policy.reviewFraction
    var strongest = primary
    if review {
        let mirrored = try adultScores(image, orientation: .mirrored)
        if mirrored.total > primary.total { strongest = mirrored }
    }
    let artReview = artwork && strongest.total < cutoff && primary.illustrated >= cutoff * 0.15
    if artReview {
        let grouped = try adultScores(artworkView(image), orientation: .upright)
        if grouped.total > strongest.total { strongest = grouped }
    }
    var result = AdultScreening(illustrated: strongest.illustrated, explicit: strongest.explicit,
                          suggestive: strongest.suggestive, score: strongest.total, threshold: cutoff,
                          ms: clockMS() - started, primaryScore: primary.total, views: (review ? 2 : 1) + (artReview ? 1 : 0))
    result.artworkReviewed = artReview
    return result
}

/// Core ML outputs may be strided or half precision. Convert the prototype bank
/// only after detecting a person; clear images never pay for mask decoding.
private struct Tensor {
    let a: MLMultiArray
    let strides: [Int]
    let kind: MLMultiArrayDataType
    let pointer: UnsafeMutableRawPointer
    init(_ a: MLMultiArray) throws {
        guard [.float16, .float32, .double].contains(a.dataType) else { throw FilterError.message("Unexpected model output type.") }
        self.a = a; kind = a.dataType; pointer = a.dataPointer; strides = a.strides.map(\.intValue)
    }
    @inline(__always) func value(_ offset: Int) -> Float {
        switch kind {
        case .float32: return pointer.assumingMemoryBound(to: Float.self)[offset]
        case .float16: return Float(pointer.assumingMemoryBound(to: Float16.self)[offset])
        default: return Float(pointer.assumingMemoryBound(to: Double.self)[offset])
        }
    }
}

func yolo(_ image: CGImage, profile: Profile, policy: Policy, trace: ScanTimings) throws -> SelectedMatte? {
    guard let name = profile.modelName else { throw FilterError.message("Choose a YOLO26 segmentation model.") }
    let (output, content) = try predict(image, name: name, edge: 640, letterbox: true)
    let arrays = output.featureNames.compactMap { output.featureValue(for: $0)?.multiArrayValue }
    guard let r = arrays.first(where: { $0.shape.map(\.intValue) == [1, 300, 38] }),
          let p = arrays.first(where: { $0.shape.map(\.intValue) == [1, 32, 160, 160] }) else {
        throw FilterError.message("Unexpected YOLO26 output dimensions.")
    }
    let rows = try Tensor(r), proto = try Tensor(p)
    let w = Int(content.width), h = Int(content.height)
    var mask = Data(), regions = [CGRect](), planes = [Float](), logits = [Float]()
    let bank = proto.kind == .float32 && proto.strides[3] == 1 && proto.strides[2] == 160 && proto.strides[1] == 25600
        ? UnsafePointer(proto.pointer.assumingMemoryBound(to: Float.self)) : nil
    trace.next("YOLO mask decoding")
    for n in 0..<300 {
        func field(_ k: Int) -> Float { rows.value(n * rows.strides[1] + k * rows.strides[2]) }
        guard field(4) >= Float(policy.personConfidence), field(5) == 0 else { continue }
        let numbers = (0..<4).map { CGFloat(field($0)) }
        guard numbers.allSatisfy(\.isFinite), numbers[2] > numbers[0], numbers[3] > numbers[1] else { continue }
        let box = CGRect(x: numbers[0], y: numbers[1], width: numbers[2]-numbers[0], height: numbers[3]-numbers[1]).intersection(content)
        guard !box.isNull, !box.isEmpty else { continue }
        if mask.isEmpty {
            mask = Data(count: w*h)
            logits = [Float](repeating: 0, count: 25600)
        }
        if bank == nil && planes.isEmpty {
            planes = (0..<32).flatMap { c in (0..<25600).map { i in
                proto.value(c * proto.strides[1] + (i / 160) * proto.strides[2] + (i % 160) * proto.strides[3])
            } }
        }
        // Interpolation uses at most one neighboring prototype row on either side.
        // Reset and project only that band, reusing the same scratch space for every person.
        let firstRow = max(0, Int(floor(box.minY / 4)) - 1)
        let lastRow = min(160, Int(ceil(box.maxY / 4)) + 1)
        let offset = firstRow * 160, length = vDSP_Length((lastRow - firstRow) * 160)
        planes.withUnsafeBufferPointer { storage in
            let start = bank ?? storage.baseAddress!
            logits.withUnsafeMutableBufferPointer { dst in
                let target = dst.baseAddress! + offset
                vDSP_vclr(target, 1, length)
                for c in 0..<32 {
                    var weight = field(6+c)
                    vDSP_vsma(start + c*25600 + offset, 1, &weight, target, 1, target, 1, length)
                }
            }
        }
        let local = box.offsetBy(dx: -content.minX, dy: -content.minY).integral
        var found = false
        mask.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            let pixels = raw.bindMemory(to: UInt8.self)
            for y in Int(local.minY)..<Int(local.maxY) {
                let fy = min(159, max(0, (Float(y) + Float(content.minY) + 0.5) / 4 - 0.5))
                let y0 = Int(fy), y1 = min(y0+1, 159), dy = fy-Float(y0)
                for x in Int(local.minX)..<Int(local.maxX) {
                    let fx = min(159, max(0, (Float(x) + Float(content.minX) + 0.5) / 4 - 0.5))
                    let x0 = Int(fx), x1 = min(x0+1, 159), dx = fx-Float(x0)
                    let top = logits[y0*160+x0]*(1-dx) + logits[y0*160+x1]*dx
                    let bottom = logits[y1*160+x0]*(1-dx) + logits[y1*160+x1]*dx
                    if top*(1-dy) + bottom*dy > 0 { pixels[y*w+x] = 255; found = true }
                }
            }
        }
        if found {
            let rect = CGRect(x: local.minX/content.width, y: 1-local.maxY/content.height,
                              width: local.width/content.width, height: local.height/content.height)
            regions.append(rect); trace.findings.append(Finding(name + " person", Double(field(4)), rect))
        }
    }
    guard !regions.isEmpty else { return nil }
    return SelectedMatte(image: CIImage(bitmapData: mask, bytesPerRow: w, size: CGSize(width: w, height: h), format: .L8, colorSpace: nil), regions: regions)
}

/// Keep connected low-threshold edges only when the component has a high-confidence
/// core. This preserves faint boundaries while rejecting isolated noisy pixels.
private func components(_ probabilities: [Float], width w: Int, height h: Int, seed: Float, edge: Float,
                        minimum: Int, label: String, trace: ScanTimings,
                        seedMap: [Float]? = nil,
                        saveComponent: (([Int]) -> Void)? = nil) -> SelectedMatte? {
    var state = probabilities.map { $0 >= edge ? UInt8(1) : 0 }, mask = Data(count: w*h)
    var regions = [CGRect](), queue = [Int]()
    let seeds = seedMap ?? probabilities
    for i in probabilities.indices where state[i] == 1 && seeds[i] >= seed {
        queue.removeAll(keepingCapacity: true); queue.append(i); state[i] = 0
        var head = 0, peak = seeds[i], left = w, right = 0, top = h, bottom = 0
        while head < queue.count {
            let v = queue[head]; head += 1
            let x = v % w, y = v / w
            peak = max(peak, seeds[v])
            left = min(left,x); right = max(right,x); top = min(top,y); bottom = max(bottom,y)
            for ny in max(0,y-1)...min(h-1,y+1) {
                for nx in max(0,x-1)...min(w-1,x+1) where state[ny*w+nx] == 1 {
                    state[ny*w+nx] = 0; queue.append(ny*w+nx)
                }
            }
        }
        guard queue.count >= minimum else { continue }
        saveComponent?(queue)
        for v in queue { mask[v] = 255 }
        let box = CGRect(x: CGFloat(left)/CGFloat(w), y: CGFloat(h-1-bottom)/CGFloat(h),
                         width: CGFloat(right-left+1)/CGFloat(w), height: CGFloat(bottom-top+1)/CGFloat(h))
        trace.findings.append(Finding(label, Double(peak), box)); regions.append(box)
    }
    guard !regions.isEmpty else { return nil }
    return SelectedMatte(image: CIImage(bitmapData: mask, bytesPerRow: w, size: CGSize(width: w, height: h), format: .L8, colorSpace: nil), regions: regions)
}

struct SkinComponents {
    let matte: SelectedMatte
    let pixels: [[Int]]

    func retaining(_ indices: [Int]) -> SelectedMatte? {
        guard !indices.isEmpty else { return nil }
        guard indices.count != pixels.count else { return matte }
        // A rejected island can lie inside the bounding box of an accepted hand.
        // Restore the actual connected pixels, including holes between the fingers.
        var mask = Data(count: 256 * 256)
        mask.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            for index in indices { for pixel in pixels[index] { bytes[pixel] = 255 } }
        }
        return SelectedMatte(image: CIImage(bitmapData: mask, bytesPerRow: 256, size: CGSize(width: 256, height: 256),
                                            format: .L8, colorSpace: nil),
                             regions: indices.map { matte.regions[$0] })
    }
}

private func skinProbabilities(_ image: CGImage, rotated: Bool) throws -> [Float] {
    let (output, _) = try predict(image, name: "SelfieSkin", edge: 256, letterbox: false, orientation: rotated ? .upsideDown : .upright)
    guard let raw = output.featureValue(for: "skin")?.multiArrayValue, raw.shape.map(\.intValue) == [1,1,256,256] else {
        throw FilterError.message("Unexpected skin probability map.")
    }
    let prob = try Tensor(raw)
    if prob.kind == .float32 && prob.strides[2] == 256 && prob.strides[3] == 1 {
        return Array(UnsafeBufferPointer(start: prob.pointer.assumingMemoryBound(to: Float.self), count: 65536))
    }
    return (0..<65536).map { prob.value(($0 / 256)*prob.strides[2] + ($0 % 256)*prob.strides[3]) }
}

func skin(_ image: CGImage, policy: Policy, trace: ScanTimings, refineEdges: Bool) throws -> SkinComponents? {
    let primary = try skinProbabilities(image, rotated: false)
    // A weaker proposal can enter anatomical verification but cannot authorize
    // standalone paint. Its reported confidence always comes from the primary view.
    let candidateSeed = Float((policy.skinSeed + policy.skinEdge) / 2)
    guard primary.contains(where: { $0 >= candidateSeed }) else { return nil }
    var values = primary
    if refineEdges {
        // Extend connected proposals from a second orientation. An isolated patch
        // that occurs only in this view cannot seed a mask on clothing or an object.
        trace.next("skin orientation refinement")
        let other = try skinProbabilities(image, rotated: true)
        for i in values.indices { values[i] = max(values[i], other[other.count - 1 - i]) }
    }
    trace.next("skin components")
    var pixels = [[Int]]()
    let matte = components(values, width: 256, height: 256, seed: candidateSeed, edge: Float(policy.skinEdge),
                           minimum: policy.minimumSkinPixels, label: "MediaPipe body/face skin", trace: trace,
                           seedMap: primary, saveComponent: { pixels.append($0) })
    return matte.map { SkinComponents(matte: $0, pixels: pixels) }
}

func fastVision(_ image: CGImage, trace: ScanTimings) throws -> SelectedMatte? {
    try maskComponents(visionMatte(image, quality: .fast), label: "Vision person matte", trace: trace)
}

func maskComponents(_ buffer: CVPixelBuffer, label: String, trace: ScanTimings) throws -> SelectedMatte? {
    let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
    guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { throw ScanFailure.unsupported }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw ScanFailure.unsupported }
    let stride = CVPixelBufferGetBytesPerRow(buffer), bytes = base.assumingMemoryBound(to: UInt8.self)
    let values = (0..<w*h).map { Float(bytes[($0/w)*stride + $0%w]) / 255 }
    return components(values, width: w, height: h, seed: 0.85, edge: 0.50, minimum: 8, label: label, trace: trace)
}

func styleEmbedding(_ image: CGImage, classifier: Bool = false) throws -> [Float] {
    let (output, _) = try predict(image, name: classifier ? "ClassifierImage" : "RouterImage", edge: classifier ? 224 : 256, letterbox: false)
    guard let array = output.featureValue(for: "final_emb_1")?.multiArrayValue, array.count == 512 else {
        throw FilterError.message("Unexpected MobileCLIP embedding.")
    }
    let values = (0..<512).map { array[$0].floatValue }
    let length = sqrt(values.reduce(Float(0)) { $0 + $1 * $1 })
    guard length.isFinite, length > 0 else { throw ScanFailure.unsupported }
    return values.map { $0 / length }
}
