import AppKit
import CryptoKit

struct GitRelease: Decodable {
    struct Asset: Decodable { let id: Int64; let name: String; let size: Int64; let digest: String?; let browser_download_url: URL }
    let tag_name: String, draft: Bool, prerelease: Bool
    let assets: [Asset]
}
enum Updates {
    static let repo = "pmeir99/Filter-Only", bundleID = "com.pmeir99.filter-only"
    static func latest(metadataOnRateLimit: URL? = nil) async throws -> GitRelease? {
        let (data, response) = try await URLSession.shared.data(for: PrivateRelease.request("releases/latest"), delegate: TransferMetrics.shared)
        if (response as? HTTPURLResponse)?.statusCode == 404 { throw FilterError.message("GitHub could not find a release accessible to this credential. Check repository access in Settings → Updates.") }
        let metadata: Data
        if let fallback = metadataOnRateLimit,
           let status = (response as? HTTPURLResponse)?.statusCode, [403, 429].contains(status) {
            metadata = try Data(contentsOf: fallback)
        } else {
            try success(response)
            metadata = data
        }
        let r = try JSONDecoder().decode(GitRelease.self,from:metadata)
        guard !r.draft, !r.prerelease, r.tag_name.range(of:"^v1[.]0[.][0-9]+$",options:.regularExpression) != nil else {
            throw FilterError.message("Unexpected release metadata.")
        }
        return r
    }
    static func check() async throws -> GitRelease? {
        let current = Int(Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "") ?? 0
        guard let r = try await latest(), let number = Int(r.tag_name.dropFirst(5)), number > current else { return nil }
        return r
    }
    static func success(_ r: URLResponse) throws {
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw FilterError.message("\(r.url?.host ?? "GitHub") returned HTTP \((r as? HTTPURLResponse)?.statusCode ?? 0).") }
    }
    static func fetch(_ name: String, from release: GitRelease, to dest: URL) async throws {
        let expected = "https://github.com/" + repo + "/releases/download/" + release.tag_name + "/" + name
        guard let a = release.assets.first(where: { $0.name == name && $0.browser_download_url.absoluteString == expected }),
              a.size > 0, a.size <= 512*1024*1024, let digest = a.digest else { throw FilterError.message("The release is missing a verified " + name) }
        let (file,response) = try await URLSession.shared.download(for: PrivateRelease.request("releases/assets/\(a.id)", accept: "application/octet-stream"), delegate: TransferMetrics.shared)
        try success(response)
        let reader = try FileHandle(forReadingFrom:file); defer { try? reader.close() }
        var hash = SHA256(), size: Int64 = 0
        while let b = try reader.read(upToCount:1<<20), !b.isEmpty { hash.update(data:b); size += Int64(b.count) }
        let value = hash.finalize().map { String(format:"%02x",$0) }.joined()
        guard size == a.size, "sha256:" + value == digest else { throw FilterError.message("Release asset integrity check failed.") }
        try FileManager.default.moveItem(at:file,to:dest)
    }
    static func run(_ cmd: URL, _ args: [String]) throws {
        let p = Process(); p.executableURL = cmd; p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        try ResourceLog.shared.launch(p); defer { ResourceLog.shared.finished(p) }; p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw FilterError.message("Update verification failed at " + cmd.lastPathComponent + ".") }
    }
    static func stageVerified(_ release: GitRelease, in stage: URL) async throws -> URL {
        let archive = stage.appendingPathComponent("Filter-Only.zip"), signature = stage.appendingPathComponent("Filter-Only.sig")
        try await fetch("Filter-Only.zip", from: release, to: archive)
        try await fetch("Filter-Only.sig", from: release, to: signature)
        guard let digest = release.assets.first(where: { $0.name == "Filter-Only.zip" })?.digest else { throw ScanFailure.unsupported }
        try verifySignature(tag: release.tag_name, digest: digest, signature: signature)
        try run(URL(fileURLWithPath:"/usr/bin/ditto"),["-x","-k",archive.path,stage.path])
        let fresh = stage.appendingPathComponent("Filter Only.app")
        try run(URL(fileURLWithPath:"/usr/bin/codesign"),["--verify","--deep","--strict",fresh.path])
        guard let b = Bundle(url:fresh), b.bundleIdentifier == bundleID,
              release.tag_name == "v1.0." + (b.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "") else {
            throw FilterError.message("Release version or app identity does not match.")
        }
        return fresh
    }
    static func verifySignature(tag: String, digest: String, signature: URL) throws {
        guard digest.hasPrefix("sha256:"), let url = Bundle.main.url(forResource: "ReleaseKey", withExtension: "pub") else {
            throw FilterError.message("Missing update signature information.")
        }
        let signed = Data((repo + "\n" + tag + "\n" + digest.dropFirst(7) + "\n").utf8)
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: Data(contentsOf: url))
        guard key.isValidSignature(try Data(contentsOf: signature), for: signed) else {
            throw FilterError.message("This update was not signed by the release Mac.")
        }
    }
    static func install(_ release: GitRelease) async throws {
        let fm = FileManager.default, app = Bundle.main.bundleURL, token = UUID().uuidString
        let parent = app.deletingLastPathComponent(), stage = parent.appendingPathComponent(".FilterOnly-update-" + token)
        do { try fm.createDirectory(at:stage,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700]) }
        catch { throw FilterError.message("Move Filter Only to a writable Applications folder and try again.") }
        do {
            let fresh = try await stageVerified(release,in:stage)
            let helpers = app.appendingPathComponent("Contents/Helpers")
            let helper = stage.appendingPathComponent("replace")
            try fm.copyItem(at:helpers.appendingPathComponent("replace"),to:helper)
            let proc = Process(); proc.executableURL = helper
            proc.arguments = [String(ProcessInfo.processInfo.processIdentifier),app.path,fresh.path,token]
            try ResourceLog.shared.launch(proc)
        } catch { try? fm.removeItem(at:stage); throw error }
        await MainActor.run { NSApp.terminate(nil) }
    }
}
