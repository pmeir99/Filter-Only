import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum PhotoMetadata {
    static let attribute = "com.pmeir99.FilterOnly.classification"
    static let namespace = "https://github.com/pmeir99/Filter-Only/ns/classifier/1/"
    static let path = "filteronly:Classification"
    struct Saved { let record: ClassifierRecord; let location: String }
    static func json(_ record: ClassifierRecord) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(record)
    }
    static func embedded(_ source: CGImageSource) -> String? {
        guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return nil }
        return CGImageMetadataCopyStringValueWithPath(metadata, nil, path as CFString) as String?
    }
    static func read(_ url: URL) throws -> Saved {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var candidates = [Saved]()
        if let source = CGImageSourceCreateWithURL(url as CFURL,nil), let value = embedded(source),
           let record = try? decoder.decode(ClassifierRecord.self,from:Data(value.utf8)) {
            candidates.append(Saved(record:record,location:"Embedded XMP"))
        }
        let length = getxattr(url.path,attribute,nil,0,0,XATTR_NOFOLLOW)
        if length > 0 && length <= 16*1024*1024 {
            var data = Data(count:length)
            let read = data.withUnsafeMutableBytes { getxattr(url.path,attribute,$0.baseAddress,$0.count,0,XATTR_NOFOLLOW) }
            if read == length, let record = try? decoder.decode(ClassifierRecord.self,from:data) {
                candidates.append(Saved(record:record,location:"macOS file metadata"))
            }
        }
        guard let newest = candidates.max(by:{ $0.record.analyzedAt < $1.record.analyzedAt }) else {
            throw FilterError.message("No saved classification on this file.")
        }
        return newest
    }
    private static func setAttribute(_ data: Data, url: URL) throws {
        try data.withUnsafeBytes { bytes in
            guard setxattr(url.path, attribute, bytes.baseAddress, bytes.count, 0, XATTR_NOFOLLOW) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        var check = Data(count: data.count)
        let count = check.withUnsafeMutableBytes { getxattr(url.path, attribute, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) }
        guard count == data.count, check == data else { throw FilterError.message("File metadata could not be verified.") }
    }
    static func classify(_ url: URL, useSaved: Bool = false) throws -> Saved {
        var answer: Result<Saved,Error>?, error: NSError?
        NSFileCoordinator().coordinate(writingItemAt:url,options:[],error:&error) { file in
            answer = Result {
                let keys: Set<URLResourceKey> = [.isRegularFileKey,.isWritableKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey,.fileContentIdentifierKey]
                let before = try file.resourceValues(forKeys:keys)
                guard before.isRegularFile == true, before.isWritable == true, before.isSymbolicLink != true else { throw FilterError.message("The original is unavailable for writing.") }
                let temp = file.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString).appendingPathExtension(file.pathExtension)
                defer { try? FileManager.default.removeItem(at:temp) }
                try FileManager.default.copyItem(at:file,to:temp)
                let saved = useSaved ? try read(temp) : try classifyPrivate(temp)
                let location = try VisibleMetadata.apply(saved.record,at:temp)
                // Some container editors normalize custom XMP. Keep the complete model record recoverable.
                try setAttribute(json(saved.record),url:temp)
                let current = try URL(fileURLWithPath:file.path).resourceValues(forKeys:keys)
                guard before.fileContentIdentifier == current.fileContentIdentifier, before.fileSize == current.fileSize,
                      before.contentModificationDate == current.contentModificationDate else { throw FilterError.message("The original changed during classification.") }
                try Task.checkCancellation()
                _ = try FileManager.default.replaceItemAt(file,withItemAt:temp,options:.usingNewMetadataOnly)
                return Saved(record:saved.record,location:location)
            }
        }
        if let error { throw error }
        guard let answer else { throw ScanFailure.unsupported }
        return try answer.get()
    }
    private static func classifyPrivate(_ url: URL) throws -> Saved {
        var result: Result<Saved, Error>?, coordinationError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinationError) { file in
            result = Result {
                let info = try file.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.isWritableKey,.fileContentIdentifierKey,.contentModificationDateKey,.fileSizeKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true, info.isWritable == true else {
                    throw FilterError.message("The original file is unavailable for writing.")
                }
                guard let source = CGImageSourceCreateWithURL(file as CFURL,nil), let type = CGImageSourceGetType(source) else {
                    throw FilterError.message("Unsupported or unreadable image.")
                }
                let record = try ClassifierAnalysis.analyze(source)
                let data = try json(record), string = String(decoding:data,as:UTF8.self)
                try Task.checkCancellation()
                func unchanged() throws {
                    let fresh = try URL(fileURLWithPath:file.path).resourceValues(forKeys:[.fileContentIdentifierKey,.contentModificationDateKey,.fileSizeKey])
                    guard info.fileContentIdentifier == fresh.fileContentIdentifier, info.fileSize == fresh.fileSize,
                          info.contentModificationDate == fresh.contentModificationDate else { throw FilterError.message("File changed during analysis. Select it again.") }
                }
                // Only flatten-free, single-raster containers enter the Image I/O copy path.
                // For other containers retain every original byte and attach the JSON on macOS.
                if [UTType.jpeg.identifier, UTType.png.identifier].contains(type as String),
                   CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeHDRGainMap) == nil {
                    let tmp = file.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString + ".tmp")
                    defer { try? FileManager.default.removeItem(at: tmp) }
                    let tags = CGImageMetadataCreateMutable()
                    if type as String == UTType.jpeg.identifier,
                       try JPEGMetadata.write(string, source:file,to:tmp) {
                        if let check = CGImageSourceCreateWithURL(tmp as CFURL,nil), embedded(check) == string {
                            try unchanged()
                            try Task.checkCancellation()
                            _ = try FileManager.default.replaceItemAt(file,withItemAt:tmp)
                            return Saved(record:record,location:"Embedded XMP")
                        }
                        try FileManager.default.removeItem(at:tmp)
                    }
                    if CGImageMetadataRegisterNamespaceForPrefix(tags, namespace as CFString, "filteronly" as CFString, nil),
                       CGImageMetadataSetValueWithPath(tags,nil,path as CFString,string as CFString),
                       let dest = CGImageDestinationCreateWithURL(tmp as CFURL,type,1,nil),
                       CGImageDestinationCopyImageSource(dest,source,[kCGImageDestinationMetadata: tags,kCGImageDestinationMergeMetadata:true] as CFDictionary,nil),
                       let check = CGImageSourceCreateWithURL(tmp as CFURL,nil), embedded(check) == string,
                       CGImageSourceGetCount(check) == 1, CGImageSourceGetType(check) as String? == type as String {
                        try unchanged()
                        try Task.checkCancellation()
                        _ = try FileManager.default.replaceItemAt(file,withItemAt:tmp)
                        return Saved(record:record,location:"Embedded XMP")
                    }
                }
                try unchanged()
                try setAttribute(data,url:file)
                return Saved(record:record,location:"macOS file metadata")
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw FilterError.message("Could not coordinate access to the original.") }
        return try result.get()
    }
}
