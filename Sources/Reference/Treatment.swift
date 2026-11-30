import CoreImage
import Foundation

func treatment(_ photo: CIImage, settings env: [String:String]) -> CIImage {
    let rect = photo.extent
    if env["FILTER_STYLE"] == "Blur" {
        let strength = min(1,max(0.05,Double(env["FILTER_STRENGTH"] ?? "") ?? 0.35))
        let radius = max(2, min(150, rect.width * strength * 0.1))
        return photo.clampedToExtent().applyingGaussianBlur(sigma:radius).cropped(to:rect)
    } else if env["FILTER_STYLE"] == "Pixelate" {
        let strength = min(1,max(0.05,Double(env["FILTER_PIXEL_SIZE"] ?? "") ?? 0.35))
        let size = max(4, min(150, rect.width * strength * 0.1))
        return photo.clampedToExtent().applyingFilter("CIPixellate",parameters:[
            kCIInputScaleKey:size, kCIInputCenterKey:CIVector(x:rect.midX,y:rect.midY)
        ]).cropped(to:rect)
    } else {
        let hex = UInt32(env["FILTER_COLOR"] ?? "222222",radix:16) ?? 0x222222
        let fill = CIColor(red:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,blue:CGFloat(hex&255)/255)
        return CIImage(color:fill).cropped(to:rect)
    }
}
