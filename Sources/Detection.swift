import CoreGraphics
import CoreImage
import Foundation

private final class SkinPass {
    let trace = ScanTimings()
    // The writer completes before group.wait returns on the caller.
    var result: Result<SkinComponents?,Error>?
    func run(_ image: CGImage, _ policy: Policy, refineEdges: Bool) {
        result = Result { try ScanTimings.recording(trace) { try skin(image,policy:policy,trace:trace,refineEdges:refineEdges) } }
        trace.next("complete")
    }
}

func detectFrame(_ image: CGImage, size: CGSize, settings: Settings, policy: Policy, trace: ScanTimings,
                 overlapDetectors: Bool = true, detailCache: FaceAttributeCache? = nil, route: RouteChoice? = nil) throws -> (ConfirmedPeople?,String) {
    if let model = settings.workflowModel {
        return try model.detect(image, size: size, settings: settings, policy: policy, trace: trace, cache: detailCache)
    }
    let skinPass = SkinPass(), group = DispatchGroup()
    if settings.target == .both && overlapDetectors {
        DispatchQueue.global(qos:.userInitiated).async(group:group) { skinPass.run(image,policy,refineEdges:false) }
    } else if settings.target != .people { skinPass.run(image,policy,refineEdges:settings.skinOnly) }
    defer { group.wait() }
    let edge = Int(max(size.width,size.height))
    var people: ConfirmedPeople?, reasons = route.map { [$0.description] } ?? []
    if settings.target != .skin {
        trace.next("person detection")
        if settings.profile == .reference {
            people = try recognize(image,longestEdge:edge,settings:settings.environment,trace:trace)
            reasons.append(trace.recognition ?? "Proxy reference completed.")
        } else {
            let primary: Profile = route?.route == .drawing || route?.route == .pixel ? .detail : settings.profile
            var found = primary == .vision ? try fastVision(image,trace:trace)
                : try yolo(image,profile:primary,policy:policy,trace:trace)
            reasons.append(primary.rawValue)
            if found == nil && primary != settings.profile {
                found = try yolo(image,profile:settings.profile,policy:policy,trace:trace)
                reasons.append("Fallback · " + settings.profile.rawValue)
            }
            if let found { people = ConfirmedPeople(mattes:[found],faces:[]) }
            reasons.append("\(found?.regions.count ?? 0) person regions")
        }
    }
    group.wait()
    var segments: SkinComponents?
    if settings.target != .people {
        trace.stages += skinPass.trace.stages.map { Measurement(stage:"Skin · "+$0.stage,ms:$0.ms) }
        trace.models += skinPass.trace.models
        guard let r = skinPass.result else { throw FilterError.message("Missing skin model result.") }
        segments = try r.get()
    }
    var skinMatte = segments?.matte

    // Independent anatomy can recover a person missed by a single segmentation
    // pass, including a compressed or blurred frame of any size. Only an anchor
    // warrants the more expensive recovery matte.
    var support = (people?.mattes.flatMap(\.regions) ?? []) + (people?.faces ?? [])
    var checkedFaces: [PersonAnchor]?
    var checkedBodies: [CGRect]?
    let small = edge <= 128
    if people == nil && (settings.profile != .reference || settings.skinOnly) &&
        (!settings.skinOnly || (small && skinMatte != nil)) {
        trace.next("independent person confirmation")
        let raster = try recognitionRaster(image)
        var anchors: [PersonAnchor]
        if small {
            anchors = try nativePeople(raster, paddedRetry: true)
            if trace.collectPersonDetails { checkedBodies = anchors.filter { !$0.isFace }.map(\.box) }
            if anchors.isEmpty { anchors = try FaceBoxes.detect(image, trace: trace) }
        } else {
            anchors = try nativeFaces(raster)
        }
        checkedFaces = anchors.filter(\.isFace)
        if !anchors.isEmpty {
            let matte = try selectPeople(SemanticPeople.mask(image), anchors: anchors)
            if !matte.regions.isEmpty {
                support = matte.regions
                if !settings.skinOnly { people = ConfirmedPeople(mattes: [matte], faces: []) }
            } else if let ref = try recognize(image, longestEdge: edge, settings: settings.environment, trace: trace) {
                support = ref.mattes.flatMap(\.regions) + ref.faces
                if !settings.skinOnly { people = ref }
            }
            reasons.append("Independent confirmation: \(anchors.count) body/face anchors, \(support.count) supporting regions")
        }
    }
    if let segments, let candidate = skinMatte {
        func supported(_ box: CGRect) -> Bool {
            support.contains { anchor in
                let overlap = anchor.intersection(box)
                return !overlap.isNull && overlap.width*overlap.height >= 0.15 * min(anchor.width*anchor.height,box.width*box.height)
            }
        }
        let proposals = Array(zip(candidate.regions,skinPass.trace.findings))
        func accepted(_ entry: (CGRect,Finding)) -> Bool {
            supported(entry.0) || (edge > 128 && (entry.1.score ?? 0) >= policy.standaloneSeed)
        }
        if proposals.contains(where:{ !accepted($0) }) {
            trace.next("anatomical skin confirmation")
            let raster = try recognitionRaster(image)
            if let checkedFaces { support += checkedFaces.map(\.box) }
            if proposals.contains(where: { !accepted($0) }) { support += try hands(raster).map(\.box) }
            if checkedFaces == nil && proposals.contains(where: { !accepted($0) }) {
                let faceAnchors = try nativeFaces(raster)
                checkedFaces = faceAnchors
                support += faceAnchors.map(\.box)
            }
        }
        let retained = proposals.indices.filter { accepted(proposals[$0]) }
        skinMatte = segments.retaining(retained)
        if retained.count < candidate.regions.count {
            reasons.append("\(candidate.regions.count-retained.count) skin proposals lacked corresponding anatomy or standalone confidence \(policy.standaloneSeed)")
        }
    }
    if settings.target != .people {
        trace.findings += skinPass.trace.findings
        reasons.append("\(skinMatte?.regions.count ?? 0) accepted skin regions (primary seed \(policy.skinSeed), edge \(policy.skinEdge), minimum \(policy.minimumSkinPixels) px)")
    }
    if people == nil && (!settings.skinOnly || skinMatte == nil) && settings.artworkRecovery {
        trace.next("Artwork recovery")
        let (recovered, reason) = try recoverArtwork(image, settings: settings, policy: policy, trace: trace, route: route?.route)
        if let recovered {
            if trace.collectPersonDetails { describePeople(image, people: recovered, skinOnly: false, policy: policy,
                knownFaces: recovered.faces, knownBodies: nil, hasSkin: true, trace: trace, cache: detailCache) }
            return (ConfirmedPeople(mattes: recovered.mattes + (skinMatte.map { [$0] } ?? []), faces: recovered.faces), (reasons + [reason]).joined(separator: " · "))
        }
    }
    if trace.collectPersonDetails {
        describePeople(image, people: people, skinOnly: settings.skinOnly, policy: policy,
                       knownFaces: checkedFaces?.map(\.box), knownBodies: checkedBodies,
                       hasSkin: skinMatte != nil, trace: trace, cache: detailCache)
    }
    var mattes = people?.mattes ?? []
    if let skinMatte { mattes.append(skinMatte) }
    var faces = people?.faces ?? []
    // Compressed skin can fragment across the eyes and nose. Fill the inner
    // face only where an independent face box overlaps accepted skin.
    if settings.skinOnly, let skinMatte, let checkedFaces {
        for anchor in checkedFaces {
            let inner = anchor.box.insetBy(dx: anchor.box.width * 0.12, dy: anchor.box.height * 0.10)
            let area = inner.width * inner.height
            if area > 0 && skinMatte.regions.contains(where: { region in
                let shared = inner.intersection(region)
                return !shared.isNull && shared.width * shared.height >= 0.25 * area
            }) { faces.append(inner) }
        }
    }
    let result = mattes.isEmpty && faces.isEmpty ? nil : ConfirmedPeople(mattes:mattes,faces:faces)
    return (result,reasons.joined(separator:" · "))
}

/// Use synthetic pixels so warm-up never reads from the open panel.
func warmModel(_ model: WorkflowModel) throws {
    let field = CIImage(color: CIColor(red: 0.35, green: 0.40, blue: 0.44)).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 256))
    let image = try cg(field), policy = try Policy.current(), trace = ScanTimings()
    switch model {
    case .adult:
        _ = try ImageRouting.choose(image)
        _ = try screenAdultContent(image, policy: policy)
    case .attributes:
        _ = try classifyFaceAttributes(image, policy: policy)
    case .people(.reference):
        // Both qualities of the reference segmenter are conditional on image content.
        _ = try visionMatte(image, quality: .balanced)
        _ = try visionMatte(image, quality: .accurate)
        _ = try nativePeople(image, paddedRetry: true)
    default:
        _ = try model.detect(image, size: field.extent.size, settings: Settings(), policy: policy, trace: trace, cache: nil)
    }
}
