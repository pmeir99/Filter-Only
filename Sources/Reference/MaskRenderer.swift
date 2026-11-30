import CoreImage
import Foundation

func compose(_ photo: CIImage, people: ConfirmedPeople, opaqueJPEG: Bool, settings env: [String:String], trace: ScanTimings) throws -> CIImage {
    trace.next("composeGraph")
    let rect = photo.extent
    let margin = min(0.2,max(0,Double(env["FILTER_MARGIN"] ?? "") ?? 0)) * min(rect.width,rect.height)
    var mask = CIImage(color:.black).cropped(to:rect)
    if env["FILTER_SHAPE"] == "Rectangle" {
        for region in people.mattes.flatMap(\.regions) + people.faces {
            let box = CGRect(x:rect.minX+region.minX*rect.width,y:rect.minY+region.minY*rect.height,
                             width:region.width*rect.width,height:region.height*rect.height).insetBy(dx:-margin,dy:-margin)
            mask = CIImage(color:.white).cropped(to:box).composited(over:mask).cropped(to:rect)
        }
    } else {
        for selection in people.mattes {
            guard let matte = selection.image else { continue }
            let frame = selection.frame
            let aligned = matte.transformed(by:CGAffineTransform(scaleX:rect.width*frame.width/matte.extent.width,
                                                                  y:rect.height*frame.height/matte.extent.height))
                .transformed(by:CGAffineTransform(translationX:rect.minX+frame.minX*rect.width,
                                                  y:rect.minY+frame.minY*rect.height))
            mask = aligned.applyingFilter("CIMaximumCompositing",parameters:[kCIInputBackgroundImageKey:mask]).cropped(to:rect)
        }
        for face in people.faces {
            let box = CGRect(x:rect.minX+face.minX*rect.width,y:rect.minY+face.minY*rect.height,
                             width:face.width*rect.width,height:face.height*rect.height)
            guard let circle = CIFilter(name:"CIRadialGradient",parameters:["inputCenter":CIVector(x:0,y:0),
                "inputRadius0":0.99,"inputRadius1":1.0,"inputColor0":CIColor.white,"inputColor1":CIColor.black])?.outputImage else {
                throw ScanFailure.unsupported
            }
            let oval = circle.transformed(by:CGAffineTransform(scaleX:box.width/2,y:box.height/2))
                .transformed(by:CGAffineTransform(translationX:box.midX,y:box.midY)).cropped(to:box)
            mask = oval.applyingFilter("CIMaximumCompositing",parameters:[kCIInputBackgroundImageKey:mask]).cropped(to:rect)
        }
        if margin > 0 { mask = mask.applyingFilter("CIMorphologyMaximum",parameters:["inputRadius":margin]).cropped(to:rect) }
    }
    guard let threshold = CIFilter(name:"CIColorThreshold") else { throw ScanFailure.unsupported }
    threshold.setValue(mask,forKey:kCIInputImageKey)
    threshold.setValue(0.5,forKey:"inputThreshold")
    guard let binaryMask = threshold.outputImage else { throw ScanFailure.unsupported }
    let foreground = treatment(photo,settings:env)
    let painted = foreground.applyingFilter("CIBlendWithMask", parameters: [
        kCIInputBackgroundImageKey: photo, kCIInputMaskImageKey: binaryMask
    ]).cropped(to: rect)
    // Compositing the blur can otherwise smear the alpha channel at cutout edges.
    let shaped: CIImage
    if opaqueJPEG {
        shaped = painted
    } else {
        let opaqueColor = painted.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
        shaped = opaqueColor.applyingFilter("CISourceInCompositing",
            parameters: [kCIInputBackgroundImageKey: photo]).cropped(to: rect)
    }
    return shaped
}
