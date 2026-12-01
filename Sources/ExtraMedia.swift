import Foundation

enum ExtraMedia {
    static let movies = Set(["mkv","webm","avi","wmv","asf","flv","mpg","mpeg","ts","mts","m2ts","ogv","vob","mxf"])
    static let stills = Set(["qoi","exr","hdr","pcx","dpx","pfm","pgm","ppm","pam"])

    /// Convert a user-selected local container to an intermediate the native
    /// frame reader understands. The bundled codec helper has no network layer.
    static func decode(_ input: URL, folder: URL, video: Bool, progress: MovieProgress? = nil) async throws -> URL {
        let name = video ? "decoded.mov" : "decoded.png"
        let out = folder.appendingPathComponent(name), log = folder.appendingPathComponent("codec.log")
        try Data().write(to:log)
        let errors = try FileHandle(forWritingTo:log)
        let process = Process()
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg")
        let progressFile = folder.appendingPathComponent("codec-progress")
        let reportDecode = video && progress != nil
        var args = ["-nostdin","-hide_banner","-loglevel", reportDecode ? "info" : "error",
                    "-nostats","-xerror","-y","-protocol_whitelist","file"]
        if reportDecode {
            progress?.timeline(.decoding, at: 0, duration: nil)
            args += ["-stats_period", "0.25", "-progress", progressFile.path]
        }
        defer { if reportDecode { try? FileManager.default.removeItem(at: progressFile) } }
        if !video { args += ["-f","image2","-pattern_type","none"] }
        args += ["-i",input.path,"-map_metadata","-1","-map_chapters","-1"]
        if video {
            args += ["-map","0:V","-map","0:a?","-fps_mode","passthrough","-enc_time_base:v","demux","-c:v","prores_ks","-profile:v","4",
                     "-pix_fmt","yuva444p10le","-c:a","pcm_s16le","-f","mov"]
        } else {
            args += ["-map","0:v:0","-frames:v","1","-c:v","png","-pix_fmt","rgba","-update","1","-f","image2"]
        }
        process.arguments = args + [out.path]; process.standardError = errors; process.standardOutput = FileHandle.nullDevice
        try ResourceLog.shared.launch(process); defer { ResourceLog.shared.finished(process) }
        do {
            var duration: Double?, position = 0.0, nextUpdate = 0.0
            while process.isRunning {
                try Task.checkCancellation()
                if reportDecode, clockMS() >= nextUpdate {
                    if duration == nil, let header = logText(log, tail: false) {
                        duration = mediaDuration(in: header)
                    }
                    if let tail = logText(progressFile, tail: true) {
                        let times = tail.split(separator: "\n").filter { $0.hasPrefix("out_time_us=") }
                        if let us = times.last.flatMap({ Double($0.dropFirst("out_time_us=".count)) }) {
                            position = max(position, us / 1_000_000)
                        }
                    }
                    progress?.timeline(.decoding, at: position, duration: duration)
                    nextUpdate = clockMS() + 250
                }
                if let available = try? folder.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
                   available < 256*1024*1024 { throw FilterError.message("Too little free disk space to decode this file.") }
                try await Task.sleep(nanoseconds:40_000_000)
            }
            try errors.close()
            guard process.terminationStatus == 0 else {
                throw FilterError.message("FFmpeg could not decode this file. " + (logText(log, tail: true) ?? ""))
            }
            return out
        } catch {
            if process.isRunning { process.terminate(); process.waitUntilExit() }
            try? errors.close(); try? FileManager.default.removeItem(at:out); throw error
        }
    }

    /// Read bounded pieces of the helper files while FFmpeg writes them.
    private static func logText(_ url: URL, tail: Bool) -> String? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        if tail, let size = try? file.seekToEnd() {
            try? file.seek(toOffset: size > 4096 ? size - 4096 : 0)
        }
        guard let data = try? file.read(upToCount: tail ? 4096 : 16384) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func mediaDuration(in header: String) -> Double? {
        guard let start = header.range(of: "Duration: ")?.upperBound else { return nil }
        let pieces = header[start...].prefix(while: { $0 != "," && $0 != "\n" }).split(separator: ":")
        guard pieces.count == 3, let h = Double(pieces[0]), let m = Double(pieces[1]), let s = Double(pieces[2]) else { return nil }
        return 3600 * h + 60 * m + s
    }
}
