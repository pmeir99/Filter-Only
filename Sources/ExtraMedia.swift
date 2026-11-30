import Foundation

enum ExtraMedia {
    static let movies = Set(["mkv","webm","avi","wmv","asf","flv","mpg","mpeg","ts","mts","m2ts","ogv","vob","mxf"])
    static let stills = Set(["qoi","exr","hdr","pcx","dpx","pfm","pgm","ppm","pam"])

    /// Convert a user-selected local container to an intermediate the native
    /// frame reader understands. The bundled codec helper has no network layer.
    static func decode(_ input: URL, folder: URL, video: Bool) async throws -> URL {
        let name = video ? "decoded.mov" : "decoded.png"
        let out = folder.appendingPathComponent(name), log = folder.appendingPathComponent("codec.log")
        try Data().write(to:log)
        let errors = try FileHandle(forWritingTo:log)
        let process = Process()
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg")
        var args = ["-nostdin","-hide_banner","-loglevel","error","-xerror","-y","-protocol_whitelist","file"]
        if !video { args += ["-f","image2","-pattern_type","none"] }
        args += ["-i",input.path,"-map_metadata","-1","-map_chapters","-1"]
        if video {
            args += ["-map","0:V","-map","0:a?","-fps_mode","passthrough","-enc_time_base:v","demux","-c:v","prores_ks","-profile:v","4",
                     "-pix_fmt","yuva444p10le","-c:a","pcm_s16le","-f","mov"]
        } else {
            args += ["-map","0:v:0","-frames:v","1","-c:v","png","-pix_fmt","rgba","-update","1","-f","image2"]
        }
        process.arguments = args + [out.path]; process.standardError = errors; process.standardOutput = FileHandle.nullDevice
        try process.run()
        do {
            while process.isRunning {
                try Task.checkCancellation()
                if let available = try? folder.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
                   available < 256*1024*1024 { throw FilterError.message("Too little free disk space to decode this file.") }
                try await Task.sleep(nanoseconds:40_000_000)
            }
            try errors.close()
            guard process.terminationStatus == 0 else {
                let handle = try FileHandle(forReadingFrom:log); defer { try? handle.close() }
                let data = try handle.read(upToCount:4096) ?? Data()
                throw FilterError.message("FFmpeg could not decode this file. " + String(decoding:data,as:UTF8.self))
            }
            return out
        } catch {
            if process.isRunning { process.terminate(); process.waitUntilExit() }
            try? errors.close(); try? FileManager.default.removeItem(at:out); throw error
        }
    }
}
