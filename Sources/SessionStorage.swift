import Darwin
import Foundation

enum SessionStorage {
    static let directory: URL = {
        let fm = FileManager.default
        let parent = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Filter Only/Sessions")
        let session = parent.appendingPathComponent(UUID().uuidString)
        do {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            let gate = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard gate >= 0 else { throw POSIXError(.EACCES) }
            defer { close(gate) }
            guard flock(gate, LOCK_EX) == 0 else { throw POSIXError(.EBUSY) }
            try fm.createDirectory(at: session, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let lease = open(session.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard lease >= 0, flock(lease, LOCK_EX) == 0 else { throw POSIXError(.EBUSY) }
            // Keep the descriptor until process exit. A crash releases the lock.
            for url in try fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)
                where url != session && UUID(uuidString: url.lastPathComponent) != nil {
                let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                if fd >= 0 {
                    if flock(fd, LOCK_EX | LOCK_NB) == 0 { try? fm.removeItem(at: url) }
                    close(fd)
                }
            }
            return session
        } catch {
            return fm.temporaryDirectory.appendingPathComponent("FilterOnly-" + UUID().uuidString)
        }
    }()

    static func cleanLegacyUpdates() {
        let fm = FileManager.default
        let check = Process()
        let output = Pipe()
        check.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        check.arguments = ["-x", "FilterOnly"]
        check.standardOutput = output
        guard (try? check.run()) != nil else { return }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        check.waitUntilExit()
        guard check.terminationStatus == 0,
              String(decoding: data, as: UTF8.self).split(whereSeparator: { $0.isWhitespace }).compactMap({ Int32($0) }) == [getpid()] else { return }
        for url in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] {
            let name = url.lastPathComponent
            guard name.hasPrefix("FilterOnly-"), UUID(uuidString: String(name.dropFirst(11))) != nil,
                  (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                  let entries = try? fm.contentsOfDirectory(atPath: url.path),
                  Set(entries) == Set(["Filter-Only.zip", "Filter-Only.sig", "Filter Only.app"]),
                  Bundle(url: url.appendingPathComponent("Filter Only.app"))?.bundleIdentifier == Bundle.main.bundleIdentifier else { continue }
            try? fm.removeItem(at: url)
        }
    }
}
