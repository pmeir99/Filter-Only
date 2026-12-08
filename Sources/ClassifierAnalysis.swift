import Accelerate
import CoreGraphics
import Foundation
import ImageIO

struct StyleEstimate: Codable, Equatable, Sendable {
    let name: String
    let similarity: Float
}
struct ClassifierRecord: Codable, Sendable {
    let schema = 1
    let build: String
    let style: String
    let alternatives: [StyleEstimate]
    let people: [PersonDetail]
    let personCount: Int
    let nsfw: Bool
    let nsfwScore, nsfwThreshold: Double
    let policyRevision: Int
    let analyzedAt: Date
}
enum ClassifierAnalysis {
    private struct Prompt: Decodable { let route: String, vector: [Float] }
    private static let prompts = Result { () throws -> [Prompt] in
        guard let url = Bundle.main.url(forResource: "ClassifierPrompts", withExtension: "json") else { throw ScanFailure.unsupported }
        let rows = try JSONDecoder().decode([Prompt].self, from: Data(contentsOf: url))
        guard Set(rows.map(\.route)).count == 10, rows.allSatisfy({ $0.vector.count == 512 }) else { throw ScanFailure.unsupported }
        return rows
    }
    static func analyze(_ source: CGImageSource) throws -> ClassifierRecord {
        guard CGImageSourceGetCount(source) == 1 else { throw FilterError.message("Sequences and multi-page images need per-frame labels.") }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048
        ] as CFDictionary) else { throw FilterError.message("Cannot decode this image.") }
        let embedding = try styleEmbedding(image, classifier: true)
        let groups = Dictionary(grouping: try prompts.get(), by: \.route)
        let ranked = groups.map { name, rows in
            StyleEstimate(name: name, similarity: rows.map { vDSP.dot(embedding, $0.vector) }.reduce(0,+) / Float(rows.count))
        }.sorted { $0.similarity > $1.similarity }
        let style = ranked[0].similarity - ranked[1].similarity < 0.012 ? "Mixed or uncertain" : ranked[0].name
        let policy = try Policy.current(), trace = ScanTimings()
        let adult = try screenAdultContent(image, policy: policy, artwork: true)
        let segmentation = try yolo(image, profile: .extraLarge, policy: policy, trace: trace)
        var bodies = segmentation?.regions ?? []
        for box in try detailBodies(image) {
            if !bodies.contains(where: { a in
                let i = a.intersection(box)
                return !i.isNull && i.width*i.height >= 0.6 * min(a.width*a.height,box.width*box.height)
            }) { bodies.append(box) }
        }
        var faces = try FaceBoxes.detect(image, trace: trace).map(\.box)
        if ["Anime", "Cartoon", "Drawing", "Mosaic", "Pixel art", "Painting", "Sketch", "Mixed or uncertain"].contains(style) {
            let simple = try artworkView(image)
            faces += try FaceBoxes.detect(simple, trace: ScanTimings()).map(\.box)
            faces += try illustratedFaces(image).map(\.box)
        }
        describePeople(image, people: nil, skinOnly: true, policy: policy, knownFaces: faces, knownBodies: bodies,
                       hasSkin: !faces.isEmpty, trace: trace, cache: nil)
        if let issue = trace.personDetailsError { throw FilterError.message(issue) }
        let people = trace.personDetails ?? []
        return ClassifierRecord(build: Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "local",
            style: style, alternatives: Array(ranked.prefix(3)), people: people, personCount: people.count, nsfw: adult.blocksFrame,
            nsfwScore: adult.score, nsfwThreshold: adult.threshold, policyRevision: policy.revision, analyzedAt: Date())
    }
}
