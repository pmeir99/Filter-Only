import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Compare on independently decoded small inputs so detectors never receive the full-size original.
func verifyThumbnailModels(_ samples: [Sample], policy: Policy, directory: URL) async throws {
    struct Row: Codable {
        let source: String, longEdge: Int, width: Int, height: Int, subjectPresent: Bool
        let model: String, decision: String, totalMS: Double
    }
    let folder = workRoot.appendingPathComponent("thumbnail-probes")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var rows: [Row] = []
    let mainChoices: [WorkflowModel] = [.people(.fast), .people(.detail), .yuNet, .deepLab, .people(.vision)]
    for name in ["portrait.jpg", "jemison.webp", "coffee.tiff", "rocket.bmp"] {
        guard let sample = samples.first(where: { $0.file == name }),
              let source = CGImageSourceCreateWithURL(sample.url as CFURL, nil) else { throw ScanFailure.unsupported }
        for edge in [24, 48, 88] {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: edge]
            let url = folder.appendingPathComponent("\(name)-\(edge).png")
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  max(image.width, image.height) == edge,
                  let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw ScanFailure.unsupported
            }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw ScanFailure.unsupported }
            let choices = name == "portrait.jpg" && edge == 88 ? WorkflowModel.groups.flatMap { $0.1 } : mainChoices
            for choice in choices {
                var config = Settings()
                config.workflowModel = choice
                let result = try await pipeline(url, settings: config, policy: policy)
                guard let frame = result.firstFrame, result.output != nil, frame.width == image.width, frame.height == image.height,
                      !frame.models.isEmpty, (frame.adult != nil) == (choice == .adult),
                      result.summary.settings.workflowModel == choice else {
                    throw FilterError.message("\(choice.label) at \(edge) px on \(name): \(result.summary.reason)")
                }
                rows.append(Row(source: name, longEdge: edge, width: frame.width, height: frame.height, subjectPresent: sample.people,
                                model: choice.label, decision: result.summary.decision, totalMS: result.summary.totalMS))
            }
        }
    }
    try pretty(rows).write(to: directory.appendingPathComponent("thumbnail-models.json"), atomically: true, encoding: .utf8)
    for choice in mainChoices {
        for edge in [24, 48, 88] {
            let slice = rows.filter { $0.model == choice.label && $0.longEdge == edge }
            let hits = slice.filter { $0.subjectPresent && $0.decision == "Masked" }.count
            let falseMasks = slice.filter { !$0.subjectPresent && $0.decision == "Masked" }.count
            print("THUMBNAIL", choice.label, edge, "hits", hits, "false_masks", falseMasks)
        }
    }
}
