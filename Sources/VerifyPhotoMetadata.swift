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
        guard saved.location.contains("EXIF User Comment") else { throw FilterError.message("JPEG metadata did not embed: " + saved.location) }
        guard saved.record.personCount > 0 else { throw FilterError.message("Classifier missed the portrait subject") }
        guard saved.record.alternatives.count == 10 else { throw FilterError.message("Classifier did not rank all ten styles") }
        guard let source = CGImageSourceCreateWithURL(url as CFURL,nil), let value = PhotoMetadata.embedded(source) else { throw FilterError.message("Missing XMP in replaced original") }
        guard value == String(decoding:try PhotoMetadata.json(saved.record),as:UTF8.self) else { throw FilterError.message("Metadata did not round-trip in replaced original") }
        let snapshot = InputMetadata.capture(url)
        guard snapshot.classification?.personCount == saved.record.personCount,
              Set(saved.record.finderLabels).isSubset(of:Set(snapshot.finderTags)) else { throw FilterError.message("Classifier metadata missing from snapshot or Finder tags") }
        guard try pixels() == original else { throw FilterError.message("Decoded JPEG pixels changed") }

    }
    guard try FileManager.default.contentsOfDirectory(atPath:folder.path) == ["portrait.jpg"] else {
        throw FilterError.message("Classifier left a second image.")
    }
}
