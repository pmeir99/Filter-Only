import CoreGraphics
import Foundation

/// A comparison can run the configured filter or probe a specific bundled detector.
enum WorkflowModel: Codable, Hashable, Sendable {
    case people(Profile)
    case deepLab, objectBoxes, exposedSkin, yuNet, visionFaces, visionBodies, hands, attributes, adult

    static let groups: [(String, [WorkflowModel])] = [
        ("People", Profile.allCases.map(WorkflowModel.people) + [.deepLab, .objectBoxes, .visionBodies]),
        ("Faces and hands", [.yuNet, .visionFaces, .hands, .attributes]),
        ("Skin and content", [.exposedSkin, .adult])
    ]

    var label: String {
        switch self {
        case .people(let profile): return profile.rawValue
        case .deepLab: return "DeepLabV3 FP16"
        case .objectBoxes: return "YOLOv3 INT8"
        case .exposedSkin: return "MediaPipe skin"
        case .yuNet: return "YuNet faces"
        case .visionFaces: return "Vision faces"
        case .visionBodies: return "Vision body boxes"
        case .hands: return "Vision hands"
        case .attributes: return "FastFace + YuNet"
        case .adult: return "MobileNetV2 NSFW"
        }
    }

    var boxes: Bool {
        switch self {
        case .objectBoxes, .yuNet, .visionFaces, .visionBodies, .hands, .attributes: return true
        default: return false
        }
    }

    var coverage: String {
        switch self {
        case .adult: return "Full-frame classification"
        case .exposedSkin: return "Exposed skin"
        case .attributes: return "Face boxes and estimates"
        case .yuNet, .visionFaces: return "Face boxes"
        case .hands: return "Hand boxes"
        case .visionBodies, .objectBoxes: return "Person boxes"
        default: return "Person regions"
        }
    }

    func detect(_ image: CGImage, size: CGSize, settings: Settings, policy: Policy,
                trace: ScanTimings, cache: FaceAttributeCache?) throws -> (ConfirmedPeople?, String) {
        trace.next(label)
        var matte: SelectedMatte?
        var regions: [CGRect] = []
        switch self {
        case .people(.reference):
            let people = try recognize(image, longestEdge: Int(max(size.width, size.height)), settings: settings.environment, trace: trace)
            return (people, trace.recognition ?? "Proxy reference completed.")
        case .people(.vision): matte = try fastVision(image, trace: trace)
        case .people(let profile): matte = try yolo(image, profile: profile, policy: policy, trace: trace)
        case .deepLab: matte = try maskComponents(SemanticPeople.mask(image), label: label, trace: trace)
        case .exposedSkin: matte = try skin(image, policy: policy, trace: trace, refineEdges: true)?.matte
        case .objectBoxes: regions = try objectPeople(recognitionRaster(image)).map(\.box)
        case .visionBodies: regions = try detailBodies(recognitionRaster(image))
        case .yuNet, .attributes: regions = try FaceBoxes.detect(image, trace: trace).map(\.box)
        case .visionFaces: regions = try nativeFaces(recognitionRaster(image)).map(\.box)
        case .hands: regions = try detectedHandBoxes(image)
        case .adult: return (nil, "Adult score below the full-frame block threshold.")
        }
        let people: ConfirmedPeople?
        if let matte { people = ConfirmedPeople(mattes: [matte], faces: []) }
        else if !regions.isEmpty { people = ConfirmedPeople(mattes: [], faces: regions) }
        else { people = nil }
        for box in regions { trace.findings.append(Finding(label, nil, box)) }
        if self == .attributes {
            describePeople(image, people: people, skinOnly: false, policy: policy,
                           knownFaces: regions, knownBodies: nil, hasSkin: false, trace: trace, cache: cache)
        }
        return (people, "\(label) · \(matte?.regions.count ?? regions.count) regions")
    }
}

private func detectedHandBoxes(_ image: CGImage) throws -> [CGRect] {
    try hands(recognitionRaster(image)).map(\.box)
}
