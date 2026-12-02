import Foundation
import ImageIO
import CoreImage

func verifyPhotoMetadata(_ samples: [Sample]) throws {
    guard let portrait = samples.first(where:{ $0.file == "portrait.jpg" }) else { throw ScanFailure.unsupported }
    let folder = workRoot.appendingPathComponent("metadata-check")
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    let url = folder.appendingPathComponent("portrait.jpg")
    try FileManager.default.copyItem(at:portrait.url,to:url)
    func pixels() throws -> Data {
        guard let image = CIImage(contentsOf:url) else { throw ScanFailure.unsupported }
        return Data(verificationPixels(image,topRect:CGRect(x:0,y:0,width:1,height:1)))
    }
    let original = try pixels()
    for _ in 0..<2 {
        let saved = try PhotoMetadata.classify(url)
        guard saved.location == "Embedded XMP", saved.record.personCount > 0, saved.record.alternatives.count == 3,
              let source = CGImageSourceCreateWithURL(url as CFURL,nil), let value = PhotoMetadata.embedded(source),
              value == String(decoding:try PhotoMetadata.json(saved.record),as:UTF8.self), try pixels() == original else {
            throw FilterError.message("Classifier metadata or pixel round-trip failed.")
        }
    }
    guard try FileManager.default.contentsOfDirectory(atPath:folder.path) == ["portrait.jpg"] else {
        throw FilterError.message("Classifier left a second image.")
    }
}
