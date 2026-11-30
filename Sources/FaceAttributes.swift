import CoreGraphics
import CoreML

/// The landmark-validated YuNet box is bottom-left normalized. The bbox serving path
/// clips the tight face to the source and converts it to top-left pixel coordinates.
func faceAttributeCropRect(_ image: CGImage, face: CGRect, policy: Policy) -> CGRect? {
    guard !face.isNull, !face.isInfinite, !face.isEmpty,
          [face.minX, face.minY, face.maxX, face.maxY].allSatisfy(\.isFinite) else { return nil }
    let width = CGFloat(image.width), height = CGFloat(image.height)
    let extent = CGRect(x: 0, y: 0, width: width, height: height)
    let pixels = CGRect(x: face.minX * width, y: (1 - face.maxY) * height,
                        width: face.width * width, height: face.height * height).intersection(extent)
    guard !pixels.isNull, min(pixels.width, pixels.height) >= CGFloat(policy.attributeMinFacePixels) else { return nil }
    return pixels.integral.intersection(extent)
}

func faceAttributeLabels(age: Double, under18: Double, female: Double, male: Double,
                         policy: Policy) throws -> (ageBand: String, appearance: String) {
    // FP16 reductions occasionally round very slightly beyond 1.
    let scores = [under18, female, male]
    guard age.isFinite, (-0.15...100.15).contains(age),
          scores.allSatisfy({ $0.isFinite && (-0.002...1.002).contains($0) }),
          abs(female + male - 1) < 0.01 else {
        throw FilterError.message("Invalid face attribute model scores.")
    }
    let ageBand: String
    if age <= 18 - policy.attributeAgeMargin && under18 >= policy.attributeAgeConfidence {
        ageBand = "Child"
    } else if age >= 18 + policy.attributeAgeMargin && 1 - under18 >= policy.attributeAgeConfidence {
        ageBand = "Adult"
    } else { ageBand = "Unknown" }
    let appearance: String
    if female >= policy.attributeAppearanceConfidence { appearance = "Female" }
    else if male >= policy.attributeAppearanceConfidence { appearance = "Male" }
    else { appearance = "Unknown" }
    return (ageBand, appearance)
}

func classifyFaceAttributes(_ crop: CGImage, policy: Policy,
                            cache: FaceAttributeCache? = nil) throws -> (ageBand: String, appearance: String) {
    let buffer = try faceAttributeInput(crop)
    func infer() throws -> (ageBand: String, appearance: String) {
        let output = try predict(buffer, name: "FaceAttributes")
        guard let raw = output.featureValue(for: "scores")?.multiArrayValue,
              raw.shape.map(\.intValue) == [1, 4] else {
            throw FilterError.message("Unexpected face attribute model output.")
        }
        return try faceAttributeLabels(age: raw[0].doubleValue, under18: raw[1].doubleValue,
                                       female: raw[2].doubleValue, male: raw[3].doubleValue, policy: policy)
    }
    if let cache { return try cache.resolve(buffer, infer) }
    return try infer()
}
