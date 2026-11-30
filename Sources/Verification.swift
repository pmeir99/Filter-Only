import CoreImage
import Foundation
import ImageIO

func verificationPixels(_ image: CIImage, topRect: CGRect) -> [UInt8] {
    let e = image.extent
    let box = CGRect(x:e.minX+topRect.minX*e.width,y:e.minY+(1-topRect.maxY)*e.height,
                     width:topRect.width*e.width,height:topRect.height*e.height).integral
    let w = Int(box.width), h = Int(box.height)
    var values = [UInt8](repeating:0,count:w*h*4)
    values.withUnsafeMutableBytes { bytes in
        context.render(image,toBitmap:bytes.baseAddress!,rowBytes:w*4,bounds:box,format:.RGBA8,colorSpace:rgb)
    }
    return values
}

/// Exercise the actual skin-only output in the face and flight-suit regions of
/// NASA's upright and EXIF-rotated portraits. A correct verdict alone cannot
/// detect an upside-down matte or accidental full-person paint in skin mode.
func verifyTreatments(_ samples: [Sample], policy: Policy) async throws {
    let face = CGRect(x:0.40,y:0.16,width:0.06,height:0.07)
    let suit = CGRect(x:0.47,y:0.66,width:0.08,height:0.07)
    for file in ["portrait.jpg","oriented.jpg"] {
        guard let sample = samples.first(where: { $0.file == file }),
              let original = CIImage(contentsOf:sample.url,options:[.applyOrientationProperty:true]) else { throw ScanFailure.unsupported }
        let originalFace = verificationPixels(original,topRect:face)
        for style in (file == "portrait.jpg" ? Style.allCases : [.solid]) {
            var settings = Settings(); settings.target = .skin; settings.style = style; settings.color = "ff00ff"; settings.strength = 1; settings.pixelSize = 1
            settings.shape = .rectangle; settings.margin = 0.2
            let result = try await pipeline(sample.url,settings:settings,policy:policy)
            guard let url = result.output, let output = CIImage(contentsOf:url), result.summary.decision == "Masked" else { throw FilterError.message("No treatment output: "+file) }
            let after = verificationPixels(output,topRect:face)
            let indices = stride(from:0,to:after.count,by:4)
            let changed = indices.filter { i in (0..<3).contains { c in abs(Int(originalFace[i+c])-Int(after[i+c])) > 5 } }.count
            guard changed > after.count/4/3 else { throw FilterError.message("Face pixels did not receive "+style.rawValue+" in "+file) }
            if style == .solid {
                let suitPixels = verificationPixels(output,topRect:suit)
                func painted(_ d: [UInt8]) -> Int { stride(from:0,to:d.count,by:4).filter { i in d[i]>245 && d[i+1]<10 && d[i+2]>245 }.count }
                let helmet = verificationPixels(output, topRect: CGRect(x:0.73, y:0.79, width:0.09, height:0.06))
                guard painted(after) > after.count/4/2, painted(suitPixels) < suitPixels.count/4/20,
                      painted(helmet) < helmet.count/4/20 else {
                    throw FilterError.message("Skin mask misplaced on face or clothing in "+file)
                }
            }
        }
    }
    // An existing installation keeps its saved masking choices and opts in explicitly.
    var preferences = Settings()
    preferences.target = .people
    preferences.profile = .large
    preferences.nsfwBlock = false
    guard !preferences.personDetails else { throw FilterError.message("Person details must default to off.") }
    let encoded = try JSONEncoder().encode(preferences)
    var legacy = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
    legacy.removeValue(forKey: "personDetails")
    let upgraded = try JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: legacy))
    guard upgraded == preferences else { throw FilterError.message("The person details upgrade changed existing preferences.") }
    preferences.personDetails = true
    let enabled = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(preferences))
    guard enabled == preferences else { throw FilterError.message("The person details preference did not survive a relaunch.") }

    // Check that remote configuration cannot change the accepted schema or
    // smuggle invalid threshold values into the next scan.
    var bad = try JSONSerialization.jsonObject(with:JSONEncoder().encode(policy)) as! [String:Any]
    bad["skinSeed"] = -4
    let invalid = try JSONSerialization.data(withJSONObject:bad)
    guard (try? Policy.parse(invalid)) == nil else { throw FilterError.message("Invalid tuning accepted.") }
    var fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(policy)) as! [String: Any]
    for key in ["ageBoundaryMarginYears", "ageGroupMinimumProbability", "appearanceMinimumProbability", "minimumFacePixels"] {
        var invalid = fields
        invalid[key] = 0
        let data = try JSONSerialization.data(withJSONObject: invalid)
        guard (try? Policy.parse(data)) == nil else { throw FilterError.message("Invalid beta configuration: " + key) }
        fields.removeValue(forKey: key)
    }
    let previous = try Policy.parse(JSONSerialization.data(withJSONObject: fields))
    guard previous.attributeAgeMargin == 5, previous.attributeAgeConfidence == 0.8,
          previous.attributeAppearanceConfidence == 0.9, previous.attributeMinFacePixels == 32 else {
        throw FilterError.message("Older configurations lost the beta defaults.")
    }
    fields.removeValue(forKey: "adultThreshold")
    fields.removeValue(forKey: "adultReviewFraction")
    let old = try Policy.parse(JSONSerialization.data(withJSONObject: fields))
    guard old.adultCutoff == 0.5, old.reviewFraction == 0.5 else { throw FilterError.message("Older configurations lost the default adult threshold.") }
    fields["adultReviewFraction"] = 1.1
    let invalidReview = try JSONSerialization.data(withJSONObject: fields)
    guard (try? Policy.parse(invalidReview)) == nil else { throw FilterError.message("Invalid borderline review setting accepted.") }
    fields.removeValue(forKey: "adultReviewFraction")
    fields["adultThreshold"] = 1.1
    let unsafe = try JSONSerialization.data(withJSONObject: fields)
    guard (try? Policy.parse(unsafe)) == nil else { throw FilterError.message("Invalid adult threshold accepted.") }
}
