import Foundation

/// Read the encoded loop count from the animation header. Image I/O may
/// normalize or omit a positive GIF repeat count in its global properties.
/// Map the local file so large pixel payloads do not have to enter memory.
func encodedAnimationPasses(at url: URL) -> Int? {
    guard url.isFileURL, let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
    return data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Int? in
        func matches(_ offset: Int, _ text: String) -> Bool {
            guard offset >= 0, offset <= bytes.count, text.utf8.count <= bytes.count - offset else { return false }
            return zip(bytes[offset..<(offset + text.utf8.count)], text.utf8).allSatisfy(==)
        }
        func uint32(_ offset: Int, littleEndian: Bool) -> Int {
            let a = Int(bytes[offset]), b = Int(bytes[offset + 1]), c = Int(bytes[offset + 2]), d = Int(bytes[offset + 3])
            return littleEndian ? a | b << 8 | c << 16 | d << 24 : a << 24 | b << 16 | c << 8 | d
        }

        if bytes.count >= 13, matches(0, "GIF87a") || matches(0, "GIF89a") {
            let flags = Int(bytes[10])
            var offset = 13 + (flags & 0x80 == 0 ? 0 : 3 << ((flags & 7) + 1))
            // Extensions precede the first image descriptor. Skip comments,
            // graphic-control blocks and other applications by their lengths.
            while offset <= bytes.count - 3, bytes[offset] == 0x21 {
                let label = bytes[offset + 1]
                offset += 2
                if label == 0xff, offset <= bytes.count - 17, bytes[offset] == 11,
                   matches(offset + 1, "NETSCAPE2.0") || matches(offset + 1, "ANIMEXTS1.0"),
                   bytes[offset + 12] == 3, bytes[offset + 13] == 1, bytes[offset + 16] == 0 {
                    let repeats = Int(bytes[offset + 14]) | Int(bytes[offset + 15]) << 8
                    return repeats == 0 ? 0 : repeats + 1
                }
                while offset < bytes.count {
                    let length = Int(bytes[offset])
                    offset += 1
                    if length == 0 { break }
                    guard length <= bytes.count - offset else { return nil }
                    offset += length
                }
            }
            if offset < bytes.count, bytes[offset] == 0x2c { return 1 }
        } else if bytes.count >= 8, bytes[0] == 0x89, matches(1, "PNG\r\n\u{1a}\n") {
            var offset = 8
            while offset <= bytes.count - 12 {
                let length = uint32(offset, littleEndian: false)
                guard length <= bytes.count - offset - 12 else { return nil }
                if matches(offset + 4, "acTL"), length == 8 {
                    return uint32(offset + 12, littleEndian: false)
                }
                if matches(offset + 4, "IDAT") { return nil }
                offset += 12 + length
            }
        } else if matches(0, "RIFF"), matches(8, "WEBP") {
            var offset = 12
            while offset <= bytes.count - 8 {
                let length = uint32(offset + 4, littleEndian: true)
                guard length <= bytes.count - offset - 8 else { return nil }
                if matches(offset, "ANIM"), length == 6 {
                    return Int(bytes[offset + 12]) | Int(bytes[offset + 13]) << 8
                }
                if matches(offset, "ANMF") { return nil }
                offset += 8 + length + length % 2
            }
        }
        return nil
    }
}
