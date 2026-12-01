import Foundation
import CryptoKit
import Darwin

// Only the public key and signatures leave the owner's build Mac.
umask(0o077)
let fm = FileManager.default
let folder = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FilterOnlyRelease")
try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
let url = folder.appendingPathComponent("ed25519.key")
if !fm.fileExists(atPath: url.path) {
    try Curve25519.Signing.PrivateKey().rawRepresentation.write(to: url, options: .withoutOverwriting)
}
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: url))
let args = CommandLine.arguments
if args.count == 2 {
    try key.publicKey.rawRepresentation.write(to: URL(fileURLWithPath: args[1]))
} else if args.count == 4 {
    let digest = SHA256.hash(data: try Data(contentsOf: URL(fileURLWithPath: args[2]), options: .mappedIfSafe))
    let hex = digest.map { String(format:"%02x",$0) }.joined()
    let message = Data(("pmeir99/Filter-Only\n" + args[1] + "\n" + hex + "\n").utf8)
    try key.signature(for: message).write(to: URL(fileURLWithPath: args[3]))
} else { exit(2) }
