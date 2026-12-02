import Foundation
import ImageIO

extension ClassifierRecord {
    var finderLabels: [String] {
        var text = [style, "\(personCount) people", nsfw ? "NSFW" : "Below NSFW threshold"]
        let counts = Dictionary(grouping:people,by:{ $0.ageGroup + " / " + $0.presentation })
        text += counts.keys.sorted().map { "\(counts[$0]!.count) × \($0)" }
        return text.map { "Filter Only · " + $0 }
    }
}

enum VisibleMetadata {
    static func tool(_ arguments: [String]) throws -> Data {
        guard let script = Bundle.main.resourceURL?.appendingPathComponent("ExifTool/exiftool") else { throw ScanFailure.unsupported }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath:"/usr/bin/perl")
        p.arguments = [script.path,"-config",""] + arguments
        p.standardOutput = pipe
        let errors = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath:errors.path,contents:nil)
        let log = try FileHandle(forWritingTo:errors)
        defer { try? log.close(); try? FileManager.default.removeItem(at:errors) }
        p.standardError = log
        try ResourceLog.shared.launch(p); defer { ResourceLog.shared.finished(p) }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw FilterError.message((try? String(contentsOf:errors,encoding:.utf8)) ?? "Metadata writer failed.") }
        return output
    }
    static func apply(_ record: ClassifierRecord, at url: URL) throws -> String {
        let labels = record.finderLabels
        // Finder stores tags separately from embedded photo metadata.
        var target = url
        let old = try target.resourceValues(forKeys:[.tagNamesKey]).tagNames ?? []
        var fields = URLResourceValues()
        fields.tagNames = old.filter { !$0.hasPrefix("Filter Only · ") } + labels
        let formats = ["jpg","jpeg","jpe","png","tif","tiff","heic","heif","avif","webp","jp2"]
        var location = "Finder tags"
        if formats.contains(url.pathExtension.lowercased()) {
            let oldBytes = try tool(["-j","-G1","-EXIF:UserComment","-XMP-dc:Subject",url.path])
            let row = (try JSONSerialization.jsonObject(with:oldBytes) as? [[String:Any]])?.first ?? [:]
            let original = row["ExifIFD:UserComment"] as? String ?? ""
            let prefix = "[Filter Only] "
            let line = prefix + labels.map { String($0.dropFirst("Filter Only · ".count)) }.joined(separator:"; ")
            let comment = (original.components(separatedBy:"\n").filter { !$0.hasPrefix(prefix) && !$0.isEmpty } + [line]).joined(separator:"\n")
            let existing = (row["XMP-dc:Subject"] as? [String]) ?? (row["XMP-dc:Subject"] as? String).map { [$0] } ?? []
            let keywords = existing.filter { !$0.hasPrefix("Filter Only · ") } + labels
            let args = ["-overwrite_original_in_place","-EXIF:UserComment="+comment,"-XMP-dc:Subject="+keywords[0]] + keywords.dropFirst().map { "-XMP-dc:Subject+="+$0 }
            _ = try tool(args + [url.path])
            let verified = try tool(["-s3","-EXIF:UserComment",url.path])
            guard String(decoding:verified,as:UTF8.self).contains(line) else { throw FilterError.message("Could not verify the embedded EXIF User Comment.") }
            location += " and EXIF User Comment"
        }
        try target.setResourceValues(fields)
        let readback = try URL(fileURLWithPath:target.path).resourceValues(forKeys:[.tagNamesKey]).tagNames ?? []
        guard Set(labels).isSubset(of:Set(readback)) else { throw FilterError.message("This volume could not save Finder tags.") }
        return location
    }
}
