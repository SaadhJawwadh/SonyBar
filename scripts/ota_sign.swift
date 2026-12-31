#!/usr/bin/env swift
import CryptoKit
import Foundation

private func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

private func readPrivateKeyFromEnv() -> Curve25519.Signing.PrivateKey {
    guard let raw = ProcessInfo.processInfo.environment["SONYBAR_OTA_SIGNING_KEY"]?
        .trimmingCharacters(in: .whitespacesAndNewlines),
        !raw.isEmpty,
        let keyData = Data(base64Encoded: raw),
        keyData.count == 32 else {
        fail("SONYBAR_OTA_SIGNING_KEY must be set to a base64-encoded 32-byte Ed25519 private key.")
    }
    do {
        return try Curve25519.Signing.PrivateKey(rawRepresentation: keyData)
    } catch {
        fail("Invalid Ed25519 private key: \(error.localizedDescription)")
    }
}

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else {
    fail("Usage: ota_sign.swift <sign|verify|public-key> ...")
}

switch command {
case "sign":
    guard args.count == 3 else {
        fail("Usage: ota_sign.swift sign <input_file> <output_sig_file>")
    }
    let privateKey = readPrivateKeyFromEnv()
    let inputURL = URL(fileURLWithPath: args[1])
    let outputURL = URL(fileURLWithPath: args[2])
    let payload: Data
    do {
        payload = try Data(contentsOf: inputURL)
    } catch {
        fail("Failed to read input file \(inputURL.path): \(error.localizedDescription)")
    }
    let signature: Data
    do {
        signature = try privateKey.signature(for: payload)
    } catch {
        fail("Failed to sign payload: \(error.localizedDescription)")
    }
    let encoded = signature.base64EncodedString() + "\n"
    do {
        try Data(encoded.utf8).write(to: outputURL, options: .atomic)
    } catch {
        fail("Failed to write signature file \(outputURL.path): \(error.localizedDescription)")
    }

case "verify":
    guard args.count == 4 else {
        fail("Usage: ota_sign.swift verify <input_file> <sig_file> <public_key_base64>")
    }
    let inputURL = URL(fileURLWithPath: args[1])
    let sigURL = URL(fileURLWithPath: args[2])
    let publicKeyBase64 = args[3].trimmingCharacters(in: .whitespacesAndNewlines)

    guard let pubKeyData = Data(base64Encoded: publicKeyBase64), pubKeyData.count == 32,
          let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubKeyData) else {
        fail("Invalid base64 Ed25519 public key.")
    }
    let payload: Data
    let rawSig: Data
    do {
        payload = try Data(contentsOf: inputURL)
        rawSig = try Data(contentsOf: sigURL)
    } catch {
        fail("Failed to read files for verification: \(error.localizedDescription)")
    }
    guard let sigText = String(data: rawSig, encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines),
        let sigData = Data(base64Encoded: sigText),
        sigData.count == 64 else {
        fail("Invalid base64 Ed25519 signature file.")
    }
    guard publicKey.isValidSignature(sigData, for: payload) else {
        fail("Ed25519 signature verification failed.")
    }
    print("OK")

case "public-key":
    guard args.count == 1 else {
        fail("Usage: ota_sign.swift public-key")
    }
    let privateKey = readPrivateKeyFromEnv()
    print(privateKey.publicKey.rawRepresentation.base64EncodedString())

default:
    fail("Unknown command '\(command)'. Expected sign, verify, or public-key.")
}
