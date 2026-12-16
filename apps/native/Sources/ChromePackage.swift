import CryptoKit
import Foundation
import Security

/** Only the ZIP payload is handed to WebKit. Match the signed extension ID to the
 * developer's public key, and require the Web Store's own signature for a listing.
 * Format and publisher key: chromium/src/components/crx_file/{crx3.proto,crx_verifier.cc}. */
struct ChromePackage {
  let id: String
  let archive: Data
  let storeSigned: Bool

  static let limit = 64 * 1024 * 1024
  private static let publisher = Data(base64Encoded: "Yffypr/PdM0Lwf4kl8ybBCVMZY958hRTkoZ+qDZjZ88=")!
  private static let malformed = Problem("Invalid Chrome package. Choose an intact CRX3 file.")
  private static let unsigned = Problem("The Chrome extension signature could not be verified. Download a fresh copy from its publisher.")

  static func read(_ file: URL) throws -> Self {
    guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw malformed }
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    guard let data = try handle.read(upToCount: limit + 1) else { throw malformed }
    return try Self(data)
  }

  init(_ file: Data) throws {
    guard file.count <= Self.limit else { throw Problem("Choose a Chrome extension smaller than 64 MB.") }
    guard file.count >= 12, file.starts(with: [67, 114, 50, 52, 3, 0, 0, 0]) else { throw Self.malformed }
    let size = Int(file.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self)) })
    guard size <= 1_048_576, size <= file.count - 12 else { throw Self.malformed }
    let header = try Fields(file.dropFirst(12).prefix(size))
    let signed = try header.one(10000)
    let bytes = try Fields(signed).one(1)
    let payload = file.dropFirst(12 + size)
    guard bytes.count == 16, payload.starts(with: [0x50, 0x4b, 3, 4]) else { throw Self.malformed }

    var hash = SHA256()
    hash.update(data: Data("CRX3 SignedData\0".utf8))
    withUnsafeBytes(of: UInt32(signed.count).littleEndian) { hash.update(bufferPointer: $0) }
    hash.update(data: signed)
    hash.update(data: payload)
    let digest = hash.finalize()
    var developer = false, store = false
    for algorithm in [2, 3] {
      for proof in header.values[algorithm] ?? [] {
        let fields = try Fields(proof)
        let key = try fields.one(1), signature = try fields.one(2)
        guard key.count <= 4096, signature.count <= 4096 else { throw Self.malformed }
        if algorithm == 2 {
          let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
          guard let rsa = SecKeyCreateWithData(key as CFData, attributes, nil),
                SecKeyVerifySignature(rsa, .rsaSignatureDigestPKCS1v15SHA256, Data(digest) as CFData,
                                      signature as CFData, nil) else { throw Self.unsigned }
        } else {
          guard let ec = try? P256.Signing.PublicKey(derRepresentation: key),
                let sig = try? P256.Signing.ECDSASignature(derRepresentation: signature),
                ec.isValidSignature(sig, for: digest) else { throw Self.unsigned }
        }
        let fingerprint = SHA256.hash(data: key)
        if fingerprint.prefix(16).elementsEqual(bytes) { developer = true }
        if fingerprint.elementsEqual(Self.publisher) { store = true }
      }
    }
    guard developer else { throw Self.unsigned }
    id = String(decoding: bytes.flatMap { [97 + ($0 >> 4), 97 + ($0 & 15)] }, as: UTF8.self)
    storeSigned = store
    archive = payload
  }

  /** CRX3's protobuf messages consist of length-delimited byte strings. Bound the
   * number of fields and decode only lengths and tags that fit in a UInt32. */
  private struct Fields {
    var values: [Int: [Data]] = [:]

    init(_ data: Data) throws {
      var rest = data
      func number() throws -> Int {
        var value = 0
        for shift in stride(from: 0, through: 28, by: 7) {
          guard let byte = rest.popFirst(), shift < 28 || byte < 16 else { throw malformed }
          value |= Int(byte & 127) << shift
          if byte < 128 { return value }
        }
        throw malformed
      }
      for _ in 0..<32 {
        if rest.isEmpty { return }
        let tag = try number(), size = try number()
        guard tag >= 8, tag & 7 == 2, size <= rest.count else { throw malformed }
        values[tag >> 3, default: []].append(rest.prefix(size))
        rest = rest.dropFirst(size)
      }
      if !rest.isEmpty { throw malformed }
    }

    func one(_ field: Int) throws -> Data {
      guard let parts = values[field], parts.count == 1, !parts[0].isEmpty else { throw malformed }
      return parts[0]
    }
  }
}
