import Foundation

/// Edit only the standard XMP APP1 packet. Entropy-coded scans, ICC, EXIF,
/// maker notes, thumbnail data and all other JPEG segments are copied verbatim.
enum JPEGMetadata {
    private static let signature = Data("http://ns.adobe.com/xap/1.0/\u{0}".utf8)
    private static let rdf = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
    static func write(_ value: String, source: URL, to destination: URL) throws -> Bool {
        let bytes = try Data(contentsOf:source,options:.mappedIfSafe)
        guard bytes.count >= 4, bytes[0] == 255, bytes[1] == 216 else { return false }
        var pos = 2, range: Range<Int>?, packet: Data?
        while pos+4 <= bytes.count {
            let start = pos
            guard bytes[pos] == 255 else { return false }
            while pos < bytes.count && bytes[pos] == 255 { pos += 1 }
            guard pos+2 < bytes.count else { return false }
            let marker = bytes[pos]; pos += 1
            if marker == 218 || marker == 217 { break }
            let size = Int(bytes[pos])*256 + Int(bytes[pos+1])
            guard size >= 2, pos+size <= bytes.count else { return false }
            let payload = pos+2..<pos+size
            if marker == 225 && bytes[payload].starts(with:signature) {
                guard range == nil else { return false }
                range = start..<pos+size
                packet = bytes.subdata(in:(payload.lowerBound+signature.count)..<payload.upperBound)
            }
            pos += size
        }
        let empty = "<x:xmpmeta xmlns:x='adobe:ns:meta/'><rdf:RDF xmlns:rdf='" + rdf + "'><rdf:Description rdf:about=''/></rdf:RDF></x:xmpmeta>"
        guard let doc = try? XMLDocument(data:packet ?? Data(empty.utf8),options:[.nodeLoadExternalEntitiesNever,.nodePreserveAll]),
              doc.dtd == nil, let root = doc.rootElement() else { return false }
        func nodes(_ name:String, _ uri:String, _ node:XMLElement) -> [XMLElement] {
            var list = [XMLElement]()
            if node.localName == name && node.uri == uri { list.append(node) }
            for case let child as XMLElement in node.children ?? [] { list += nodes(name,uri,child) }
            return list
        }
        guard let description = nodes("Description",rdf,root).first else { return false }
        let matches = nodes("Classification",PhotoMetadata.namespace,root)
        for match in matches { match.detach() }
        let entry = XMLElement(name:"filteronly:Classification",uri:PhotoMetadata.namespace)
        entry.addNamespace(XMLNode.namespace(withName:"filteronly",stringValue:PhotoMetadata.namespace) as! XMLNode)
        entry.stringValue = value
        description.addChild(entry)
        let xml = doc.xmlData(options:[.nodePreserveAll])
        let length = 2 + signature.count + xml.count
        guard length <= 65535 else { return false }
        let replaced = range ?? (2..<2)
        guard FileManager.default.createFile(atPath:destination.path,contents:nil) else { throw CocoaError(.fileWriteUnknown) }
        let file = try FileHandle(forWritingTo:destination)
        defer { try? file.close() }
        try file.write(contentsOf:bytes[..<replaced.lowerBound])
        try file.write(contentsOf:Data([255,225,UInt8(length >> 8),UInt8(length & 255)]))
        try file.write(contentsOf:signature)
        try file.write(contentsOf:xml)
        try file.write(contentsOf:bytes[replaced.upperBound...])
        try file.synchronize()
        return true
    }
}
