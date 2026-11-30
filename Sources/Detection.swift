import CoreGraphics
import CoreImage
import Foundation

private final class SkinPass {
    let trace = ScanTimings()
    // The writer completes before group.wait returns on the caller.
    var result: Result<SelectedMatte?,Error>?
    func run(_ image: CGImage, _ policy: Policy) {
        result = Result { try ScanTimings.recording(trace) { try skin(image,policy:policy,trace:trace) } }
        trace.next("complete")
    }
}

func detectFrame(_ image: CGImage, size: CGSize, settings: Settings, policy: Policy, trace: ScanTimings,
                 overlapDetectors: Bool = true) throws -> (ConfirmedPeople?,String) {
    let skinPass = SkinPass(), group = DispatchGroup()
    if settings.target == .both && overlapDetectors {
        DispatchQueue.global(qos:.userInitiated).async(group:group) { skinPass.run(image,policy) }
    } else if settings.target != .people { skinPass.run(image,policy) }
    defer { group.wait() }
    let edge = Int(max(size.width,size.height))
    var people: ConfirmedPeople?, reasons = [String]()
    if settings.target != .skin {
        trace.next("person detection")
        if settings.profile == .reference {
            people = try recognize(image,longestEdge:edge,settings:settings.environment,trace:trace)
            reasons.append(trace.recognition ?? "Proxy reference completed.")
        } else {
            let found = settings.profile == .vision ? try fastVision(image,trace:trace)
                : try yolo(image,profile:settings.profile,policy:policy,trace:trace)
            if let found { people = ConfirmedPeople(mattes:[found],faces:[]) }
            reasons.append("\(found?.regions.count ?? 0) person regions from \(settings.profile.rawValue)")
        }
    }
    group.wait()
    var skinMatte: SelectedMatte?
    if settings.target != .people {
        trace.stages += skinPass.trace.stages.map { Measurement(stage:"Skin · "+$0.stage,ms:$0.ms) }
        trace.models += skinPass.trace.models
        guard let r = skinPass.result else { throw FilterError.message("Missing skin model result.") }
        skinMatte = try r.get()
    }

    // Low-detail texture occasionally resembles skin at one resolution. Use
    // anatomical evidence before accepting such a proposal, and rescue small
    // faces that the modern instance model misses after upscaling.
    var support = (people?.mattes.flatMap(\.regions) ?? []) + (people?.faces ?? [])
    if edge <= 128 && people == nil && (settings.profile != .reference || settings.target == .skin)
        && (settings.target != .skin || skinMatte != nil) {
        trace.next("small image confirmation")
        let raster = try recognitionRaster(image)
        var anchors = try nativePeople(raster,paddedRetry:true)
        if anchors.isEmpty { anchors = try FaceBoxes.detect(image) }
        if settings.profile != .reference || settings.target == .skin {
            if !anchors.isEmpty {
                let matte = try selectPeople(SemanticPeople.mask(image),anchors:anchors)
                if !matte.regions.isEmpty {
                    support = matte.regions
                    if settings.target != .skin { people = ConfirmedPeople(mattes:[matte],faces:[]) }
                } else if let ref = try recognize(image,longestEdge:edge,settings:settings.environment,trace:trace) {
                    support = ref.mattes.flatMap(\.regions) + ref.faces
                    if settings.target != .skin { people = ref }
                }
            }
        }
        reasons.append("Small-image confirmation: \(anchors.count) body/face anchors, \(support.count) supporting regions")
    }
    if let candidate = skinMatte {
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
            support += try hands(raster).map(\.box)
            if proposals.contains(where:{ !accepted($0) }) {
                support += try nativePeople(raster,paddedRetry:false).filter(\.isFace).map(\.box)
            }
        }
        let retained = proposals.filter(accepted).map { $0.0 }
        if retained.isEmpty { skinMatte = nil }
        else if retained.count < candidate.regions.count, let raw = candidate.image {
            let e = raw.extent
            var gate = CIImage(color:.black).cropped(to:e)
            for box in retained {
                let pixels = CGRect(x:box.minX*e.width,y:box.minY*e.height,width:box.width*e.width,height:box.height*e.height)
                gate = CIImage(color:.white).cropped(to:pixels).composited(over:gate)
            }
            let masked = raw.applyingFilter("CIMinimumCompositing",parameters:[kCIInputBackgroundImageKey:gate])
            skinMatte = SelectedMatte(image:masked,regions:retained)
        }
        if retained.count < candidate.regions.count {
            reasons.append("\(candidate.regions.count-retained.count) skin proposals lacked corresponding anatomy or standalone confidence \(policy.standaloneSeed)")
        }
    }
    if settings.target != .people {
        trace.findings += skinPass.trace.findings
        reasons.append("\(skinMatte?.regions.count ?? 0) accepted skin regions (seed \(policy.skinSeed), edge \(policy.skinEdge), minimum \(policy.minimumSkinPixels) px)")
    }
    var mattes = people?.mattes ?? []
    if let skinMatte { mattes.append(skinMatte) }
    let faces = people?.faces ?? []
    let result = mattes.isEmpty && faces.isEmpty ? nil : ConfirmedPeople(mattes:mattes,faces:faces)
    return (result,reasons.joined(separator:" · "))
}

/// Prime the same on-device kernels used by an import while the user chooses
/// a file. A scan that arrives early records its wait in its own wall clock.
func warmModels(_ settings: Settings, policy: Policy) throws {
    let field = CIImage(color:CIColor(red:0.35,green:0.40,blue:0.44)).cropped(to:CGRect(x:0,y:0,width:320,height:256))
    let image = try cg(field), trace = ScanTimings()
    _ = try ScanTimings.recording(trace) { try detectFrame(image,size:field.extent.size,settings:settings,policy:policy,trace:trace) }
}
