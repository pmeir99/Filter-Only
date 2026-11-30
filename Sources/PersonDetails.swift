import CoreGraphics
import CoreVideo
import Foundation
import Vision

struct PersonDetail: Codable {
    let index: Int
    let box: [Double]
    var faceBox: [Double]?
    var ageGroup = "Unknown"
    var presentation = "Unknown"
    var reason: String?
}

typealias FaceAttributeLabels = (ageBand: String, appearance: String)

/// Confined to one Job's serial media queue. Only identical model inputs can
/// share an answer. Nothing tracks an identity between frames or files.
final class FaceAttributeCache {
    private var recent: [(pixels: Data, labels: FaceAttributeLabels)] = []

    func resolve(_ buffer: CVPixelBuffer, _ infer: () throws -> FaceAttributeLabels) rethrows -> FaceAttributeLabels {
        guard let pixels = Self.snapshot(buffer) else { return try infer() }
        if let index = recent.firstIndex(where: { $0.pixels == pixels }) {
            let hit = recent.remove(at: index)
            recent.append(hit)
            return hit.labels
        }
        let labels = try infer()
        if recent.count == 4 { recent.removeFirst() }
        recent.append((pixels, labels))
        return labels
    }

    private static func snapshot(_ buffer: CVPixelBuffer) -> Data? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetWidth(buffer) == 128, CVPixelBufferGetHeight(buffer) == 128,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(buffer), row = 128 * 4
        if stride == row { return Data(bytes: base, count: row * 128) }
        var bytes = Data(capacity: row * 128)
        for y in 0..<128 { bytes.append(base.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self), count: row) }
        return bytes
    }
}

private func normalizedBox(_ rect: CGRect) -> [Double] {
    [rect.minX, rect.minY, rect.width, rect.height]
}

private func containsFace(_ person: CGRect, _ face: CGRect) -> Bool {
    guard !face.isEmpty, person.contains(CGPoint(x: face.midX, y: face.midY)) else { return false }
    let overlap = person.intersection(face)
    return !overlap.isNull && overlap.width * overlap.height >= face.width * face.height * 0.60
}

/// Ambiguous faces never get assigned by array order or by nearest center.
func assignPersonFaces(bodies: [CGRect], faces: [CGRect]) -> [Int?] {
    var selected = Array<Int?>(repeating: nil, count: bodies.count)
    var faceCounts = Array(repeating: 0, count: bodies.count)
    for (faceIndex, face) in faces.enumerated() {
        var owners = 0, owner = 0
        for (personIndex, person) in bodies.enumerated() where containsFace(person, face) {
            owners += 1
            owner = personIndex
            faceCounts[personIndex] += 1
        }
        if owners == 1 { selected[owner] = faceIndex }
    }
    for i in selected.indices where faceCounts[i] != 1 { selected[i] = nil }
    return selected
}

private func ordered(_ boxes: [CGRect]) -> [CGRect] {
    boxes.filter { !$0.isEmpty }.sorted {
        if $0.midX != $1.midX { return $0.midX < $1.midX }
        return $0.midY > $1.midY
    }
}

private func uniqueBoxes(_ boxes: [CGRect]) -> [CGRect] {
    var result: [CGRect] = []
    for box in ordered(boxes) {
        let duplicate = result.contains { existing in
            let overlap = box.intersection(existing)
            guard !overlap.isNull else { return false }
            let area = overlap.width * overlap.height
            return area >= 0.65 * (box.width * box.height + existing.width * existing.height - area)
        }
        if !duplicate { result.append(box) }
    }
    return result
}

private func detailBodies(_ image: CGImage) throws -> [CGRect] {
    let request = VNDetectHumanRectanglesRequest()
    request.upperBodyOnly = false
    try ScanTimings.measure("Person details · Vision bodies") {
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    }
    return (request.results ?? []).filter { $0.confidence >= 0.60 }.map(\.boundingBox)
}

/// Report-only work. An optional classifier or localizer failure cannot turn a
/// masked decision into a clear result or prevent the filtered export.
func describePeople(_ image: CGImage, people: ConfirmedPeople?, skinOnly: Bool, policy: Policy,
                    knownFaces: [CGRect]?, knownBodies: [CGRect]?, trace: ScanTimings,
                    cache: FaceAttributeCache?) {
    trace.next("Person details")
    var bodies = people?.mattes.flatMap(\.regions) ?? []
    var faces = knownFaces ?? trace.referenceFaces
    let faceOnlyRegions = people?.faces ?? []
    do {
        if skinOnly {
            // Skin masks have no person IDs; hands and feet are not person boxes.
            // Request only the observations not already produced during masking.
            if let knownBodies {
                bodies = knownBodies
                if faces == nil { faces = try nativeFaces(image).map(\.box) }
            } else if faces == nil {
                let anchors = try nativePeople(image, paddedRetry: false)
                bodies = anchors.filter { !$0.isFace }.map(\.box)
                faces = anchors.filter(\.isFace).map(\.box)
            } else {
                bodies = try detailBodies(image)
            }
        } else {
            guard people != nil else { trace.personDetails = []; return }
            if let referenceBodies = trace.referenceBodies { bodies = uniqueBoxes(referenceBodies) }
            if faces == nil { faces = try nativeFaces(image).map(\.box) }
        }
    } catch {
        trace.personDetailsError = "Person details unavailable: " + error.localizedDescription
    }

    // Reference recognition can localize the same face with both Vision and
    // YuNet. Its explicit face masks and skin-only face detections can also be
    // valid reports when a body rectangle was unavailable.
    let detected = uniqueBoxes((faces ?? []) + faceOnlyRegions + (trace.referenceStandaloneFaces ?? []))
    let standalone = skinOnly ? detected : uniqueBoxes(faceOnlyRegions + (trace.referenceStandaloneFaces ?? []))
    for face in standalone where !bodies.contains(where: { containsFace($0, face) }) {
        bodies.append(face)
    }
    bodies = ordered(bodies)
    let matches = assignPersonFaces(bodies: bodies, faces: detected)
    trace.personDetails = bodies.indices.map { i in
        var detail = PersonDetail(index: i + 1, box: normalizedBox(bodies[i]))
        guard let j = matches[i] else {
            detail.reason = trace.personDetailsError ?? "No uniquely matched face"
            return detail
        }
        let face = detected[j]
        detail.faceBox = normalizedBox(face)
        guard let rect = faceAttributeCropRect(image, face: face, policy: policy), let crop = image.cropping(to: rect) else {
            detail.reason = "Insufficient face detail"
            return detail
        }
        do {
            let labels = try classifyFaceAttributes(crop, policy: policy, cache: cache)
            detail.ageGroup = labels.ageBand
            detail.presentation = labels.appearance
            if detail.ageGroup == "Unknown" || detail.presentation == "Unknown" {
                detail.reason = "Uncertain model estimate"
            }
        } catch {
            detail.reason = "Estimate unavailable: " + error.localizedDescription
        }
        return detail
    }
}
