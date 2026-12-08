import Foundation
import ImageIO

struct InputMetadata: Codable, Sendable {
    let properties: [String: MetadataValue]
    let finderTags: [String]
    let classification: ClassifierRecord?
    let classificationLocation: String?
    static func capture(_ url: URL) -> InputMetadata {
        var values = [String:MetadataValue]()
        if let source = CGImageSourceCreateWithURL(url as CFURL,[kCGImageSourceShouldCache:false] as CFDictionary),
           let info = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any] {
            values = info.mapValues(MetadataValue.init)
        }
        let saved = try? PhotoMetadata.read(url)
        return InputMetadata(properties:values,finderTags:(try? url.resourceValues(forKeys:[.tagNamesKey]).tagNames) ?? [],
                             classification:saved?.record,classificationLocation:saved?.location)
    }
}

indirect enum MetadataValue: Codable, Sendable {
    case string(String), number(Double), bool(Bool), array([MetadataValue]), object([String:MetadataValue])
    init(_ value: Any) {
        switch value {
        case let d as [String:Any]: self = .object(d.mapValues(MetadataValue.init))
        case let a as [Any]: self = .array(a.map(MetadataValue.init))
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { self = .bool(n.boolValue) }
            else if n.doubleValue.isFinite { self = .number(n.doubleValue) }
            else { self = .string(n.stringValue) }
        case let data as Data: self = .string("Binary metadata (\(data.count) bytes)")
        default: self = .string(String(describing:value))
        }
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode([MetadataValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String:MetadataValue].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}
