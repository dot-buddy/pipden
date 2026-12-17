// Signs a release zip for the updater: prints the base64 Ed25519 signature of the file.
//   UPDATE_SIGNING_KEY=<base64 private key> swift scripts/sign-update.swift pipden-1.2.3.zip > pipden-1.2.3.zip.sig2
// With --public-key instead of a file: prints the public key that belongs to UPDATE_SIGNING_KEY.
// With --new-key instead of a file: prints a new private key and its public key (publicKey in Sources/pipden/App/Release.swift), one per line.
import CryptoKit
import Foundation

if CommandLine.arguments.dropFirst() == ["--new-key"] {
    let key = Curve25519.Signing.PrivateKey()
    print(key.rawRepresentation.base64EncodedString())
    print(key.publicKey.rawRepresentation.base64EncodedString())
    exit(0)
}
if CommandLine.arguments.dropFirst() == ["--public-key"], let b64 = ProcessInfo.processInfo.environment["UPDATE_SIGNING_KEY"],
   let raw = Data(base64Encoded: b64.trimmingCharacters(in: .whitespacesAndNewlines)), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) {
    print(key.publicKey.rawRepresentation.base64EncodedString())
    exit(0)
}
guard CommandLine.arguments.count == 2, let b64 = ProcessInfo.processInfo.environment["UPDATE_SIGNING_KEY"],
      let raw = Data(base64Encoded: b64.trimmingCharacters(in: .whitespacesAndNewlines)), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw),
      let data = FileManager.default.contents(atPath: CommandLine.arguments[1]) else {
    FileHandle.standardError.write(Data("usage: UPDATE_SIGNING_KEY=… swift scripts/sign-update.swift <file> | --public-key | --new-key\n".utf8))
    exit(2)
}
print(try key.signature(for: data).base64EncodedString())
