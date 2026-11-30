import Darwin
import Foundation

@main struct Replace {
    static func main() {
        let args = CommandLine.arguments
        guard args.count == 5, let pid = Int32(args[1]), let id = UUID(uuidString:args[4]) else { exit(2) }
        let live = URL(fileURLWithPath:args[2]), fresh = URL(fileURLWithPath:args[3]), stage = fresh.deletingLastPathComponent()
        guard stage.deletingLastPathComponent() == live.deletingLastPathComponent(),
              stage.lastPathComponent == ".FilterOnly-update-" + id.uuidString else { exit(2) }
        let ack = FileManager.default.temporaryDirectory.appendingPathComponent("FilterOnly-ready-"+id.uuidString)
        defer { try? FileManager.default.removeItem(at:ack) }
        for _ in 0..<300 where kill(pid,0) == 0 { usleep(100_000) }
        guard kill(pid,0) != 0 else { exit(3) }
        func swap() -> Bool { renamex_np(live.path,fresh.path,UInt32(RENAME_SWAP)) == 0 }
        func launch(_ arguments: [String]) throws -> Process {
            let p = Process(); p.executableURL = live.appendingPathComponent("Contents/MacOS/FilterOnly")
            p.arguments = arguments; try p.run(); return p
        }
        guard swap() else { _ = try? launch([]); exit(4) }
        let child = try? launch(["--updated",id.uuidString])
        for _ in 0..<450 {
            if FileManager.default.fileExists(atPath:ack.path) { try? FileManager.default.removeItem(at:stage); return }
            if child?.isRunning != true { break }
            usleep(100_000)
        }
        if child?.isRunning == true { child?.terminate(); child?.waitUntilExit() }
        if swap() { _ = try? launch([]); try? FileManager.default.removeItem(at:stage) }
        exit(5)
    }
}
