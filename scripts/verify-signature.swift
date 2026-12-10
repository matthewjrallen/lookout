import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4, let key = Data(base64Encoded: arguments[1]),
      let signature = Data(base64Encoded: arguments[2]) else { exit(2) }
let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: key)
let file = try Data(contentsOf: URL(fileURLWithPath: arguments[3]), options: .mappedIfSafe)
if !publicKey.isValidSignature(signature, for: file) {
    FileHandle.standardError.write(Data("Invalid EdDSA signature for \(arguments[3])\n".utf8))
    exit(1)
}
