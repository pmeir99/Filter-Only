import Foundation

// resvg renders local, static SVG. Reject anything whose interactive display
// could differ from that raster, including external styles and image references.
private final class SVGCheck: NSObject, XMLParserDelegate {
    var failure: String?, root = false
    var longest: Double = 0
    private var sheet: String?
    private func unsafeCSS(_ css: String) -> Bool {
        let text = css.lowercased()
        let local = text.replacingOccurrences(of: #"url\(\s*['"]?#[\w:.-]+['"]?\s*\)"#,with:"",options:.regularExpression)
        return local.contains("@") || local.contains("url(") || local.contains("\\")
            || local.range(of:#"(:hover|:active|:focus|:target|animation\s*:|transition\s*:)"#,options:.regularExpression) != nil
    }
    func parser(_ parser: XMLParser,foundCharacters text: String) { if sheet != nil { sheet?.append(text) } }
    func parser(_ parser: XMLParser,foundCDATA data: Data) {
        if sheet != nil { sheet?.append(String(decoding:data,as:UTF8.self)) }
    }
    func parser(_ parser: XMLParser,didEndElement name: String,namespaceURI: String?,qualifiedName: String?) {
        if name.lowercased() == "style", let content = sheet {
            if unsafeCSS(content) { failure = "Dynamic CSS or an external SVG stylesheet resource is unsupported."; parser.abortParsing() }
            sheet = nil
        }
    }
    private func length(_ value: String?) -> Double? {
        guard let value else { return nil }
        let units = [("px",1.0),("in",96.0),("cm",96.0/2.54),("mm",96.0/25.4),("pt",96.0/72),("pc",16.0)]
        for (suffix, scale) in units where value.hasSuffix(suffix) {
            return Double(value.dropLast(suffix.count)).map { $0 * scale }
        }
        return Double(value)
    }
    let allowed = Set("svg g defs style rect circle ellipse line polyline polygon path lineargradient radialgradient stop clippath mask pattern marker image text tspan textpath use symbol title desc metadata filter feblend fecolormatrix fecomponenttransfer fecomposite feconvolvematrix fediffuselighting fedisplacementmap fedistantlight fedropshadow feflood fefunca fefuncb fefuncg fefuncr fegaussianblur feimage femerge femergenode femorphology feoffset fepointlight fespecularlighting fespotlight fetile feturbulence switch".split(separator:" ").map(String.init))
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String:String]) {
        let tag = name.lowercased()
        func reject(_ reason: String) { failure = reason; parser.abortParsing() }
        if !root {
            guard tag == "svg" else { reject("Invalid SVG root."); return }
            root = true
            let view = (attributes["viewBox"] ?? "").split(whereSeparator: { $0 == "," || $0.isWhitespace }).compactMap { Double($0) }
            let w = length(attributes["width"]) ?? (view.count == 4 ? view[2] : 300)
            let h = length(attributes["height"]) ?? (view.count == 4 ? view[3] : 150)
            guard w.isFinite, h.isFinite, w > 0, h > 0 else { reject("Invalid SVG viewport."); return }
            longest = max(w,h)
        }
        if tag == "style" { sheet = "" }
        guard allowed.contains(tag) else { reject("Unsupported or dynamic SVG element <\(name)>."); return }
        for (key, raw) in attributes {
            let key = key.lowercased(), v = raw.trimmingCharacters(in:.whitespacesAndNewlines), s = v.lowercased()
            if key.hasPrefix("on") || key == "xml:base" { reject("Dynamic SVG attributes are unsupported."); return }
            if key == "href" || key.hasSuffix(":href") {
                let raster = ["data:image/png;base64,", "data:image/jpeg;base64,", "data:image/gif;base64,", "data:image/webp;base64,"].first(where:s.hasPrefix)
                if (tag == "image" || tag == "feimage"), let raster {
                    // Animated nested images would otherwise expose only their poster frame.
                    guard let data = Data(base64Encoded: String(v.dropFirst(raster.count)), options:.ignoreUnknownCharacters),
                          let source = CGImageSourceCreateWithData(data as CFData,nil), CGImageSourceGetCount(source) == 1,
                          let type = CGImageSourceGetType(source) as String?,
                          ["public.png","public.jpeg","com.compuserve.gif","org.webmproject.webp"].contains(type) else {
                        reject("Animated or unreadable embedded SVG image."); return
                    }
                } else if !v.hasPrefix("#") { reject("SVG references an external resource."); return }
            }
            if !s.hasPrefix("data:") && (s.contains("@import") || s.contains("\\") ||
                s.replacingOccurrences(of: #"url\(\s*['\"]?#[\w:.-]+['\"]?\s*\)"#, with:"",options:.regularExpression).contains("url(")) {
                reject("Unsupported SVG resource reference."); return
            }
        }
    }
    func parser(_ parser: XMLParser, foundProcessingInstructionWithTarget target: String, data: String?) {
        failure = "External SVG processing instructions are unsupported."; parser.abortParsing()
    }
}
import ImageIO
func renderSVG(_ input: URL, folder: URL) throws -> URL {
    var file = input
    if try prefix(input,length:2) == Data([0x1f,0x8b]) {
        let child = Process(), pipe = Pipe()
        child.executableURL = URL(fileURLWithPath:"/usr/bin/gzip"); child.arguments = ["-dc",input.path]
        child.standardOutput = pipe; child.standardError = FileHandle.nullDevice
        try ResourceLog.shared.launch(child); defer { ResourceLog.shared.finished(child) }
        defer {
            try? pipe.fileHandleForReading.close()
            if child.isRunning { child.terminate(); child.waitUntilExit() }
        }
        var bytes = Data()
        while let part = try pipe.fileHandleForReading.read(upToCount:65536), !part.isEmpty {
            guard bytes.count + part.count <= 32*1024*1024 else { throw FilterError.message("Inflated SVG exceeds 32 MiB.") }
            bytes.append(part)
        }
        child.waitUntilExit()
        guard child.terminationStatus == 0 else { throw FilterError.message("Invalid gzip-compressed SVG.") }
        file = folder.appendingPathComponent("expanded.svg"); try bytes.write(to:file)
    }
    let data = try Data(contentsOf:file,options:.mappedIfSafe)
    guard data.count <= 32*1024*1024, let text = String(data:data,encoding:.utf8), !text.lowercased().contains("<!doctype") else {
        throw FilterError.message("SVG must be UTF-8 and self-contained, up to 32 MiB.")
    }
    let check = SVGCheck(), parser = XMLParser(data:data)
    parser.shouldResolveExternalEntities = false; parser.delegate = check
    guard parser.parse(), check.root, check.failure == nil else { throw FilterError.message(check.failure ?? "Malformed SVG.") }
    let out = folder.appendingPathComponent("raster.png")
    let p = Process(); p.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/resvg")
    // Fit either dimension in 4096 px before allocating the SVG surface.
    p.arguments = (check.longest > 4096 ? ["--zoom",String(4096 / check.longest)] : []) + [file.path,out.path]
    p.standardError = FileHandle.nullDevice
    try ResourceLog.shared.launch(p); defer { ResourceLog.shared.finished(p) }; p.waitUntilExit()
    guard p.terminationStatus == 0 else { throw FilterError.message("resvg could not rasterize this SVG.") }
    return out
}
