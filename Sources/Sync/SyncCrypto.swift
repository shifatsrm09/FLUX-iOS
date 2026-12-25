import Foundation
import Security
import CryptoKit
import CMonocypher

enum SyncFailure: Error { case invalid, unavailable, revoked, storage, http(Int) }

extension Data {
    var syncHex: String { map { String(format: "%02x", $0) }.joined() }

    init(syncHex text: String) throws {
        guard text.utf8.count == 64, text.allSatisfy({ "0123456789abcdef".contains($0) }) else {
            throw SyncFailure.invalid
        }
        self.init()
        var slice = text[...]
        while !slice.isEmpty {
            guard let byte = UInt8(slice.prefix(2), radix: 16) else { throw SyncFailure.invalid }
            append(byte)
            slice = slice.dropFirst(2)
        }
    }

    static func randomBytes(_ count: Int) -> Data {
        Data((0..<count).map { _ in UInt8.random(in: 0...255) })
    }

    var sha256: Data { Data(SHA256.hash(data: self)) }
}

// Desktop wire format: 24-byte nonce, 16-byte tag, XChaCha20-Poly1305 ciphertext.
struct SyncKey {
    let bytes: Data

    func seal<T: Encodable>(_ value: T, binding: String) throws -> String {
        let plain = [UInt8](try JSONEncoder().encode(value))
        let nonce = [UInt8](Data.randomBytes(24)), ad = Array(binding.utf8)
        var tag = [UInt8](repeating: 0, count: 16)
        var cipher = [UInt8](repeating: 0, count: plain.count)
        guard bytes.count == 32 else { throw SyncFailure.invalid }
        crypto_aead_lock(&cipher, &tag, Array(bytes), nonce, ad, ad.count, plain, plain.count)
        return Data(nonce + tag + cipher).base64EncodedString()
    }

    func open<T: Decodable>(_ value: String, binding: String) throws -> T {
        guard bytes.count == 32, let data = Data(base64Encoded: value), data.count > 40 else {
            throw SyncFailure.invalid
        }
        let ad = Array(binding.utf8), cipher = Array(data.dropFirst(40))
        var plain = [UInt8](repeating: 0, count: cipher.count)
        guard crypto_aead_unlock(&plain, Array(data[24..<40]), Array(bytes), Array(data.prefix(24)),
                                 ad, ad.count, cipher, cipher.count) == 0 else { throw SyncFailure.invalid }
        return try JSONDecoder().decode(T.self, from: Data(plain))
    }

    func recordID(_ type: String, _ url: String) -> String {
        var name = url.removingPercentEncoding ?? url
        while name.last == "/" { name.removeLast() }
        let mac = HMAC<SHA256>.authenticationCode(for: Data((type + ":" + name).utf8),
                                                   using: SymmetricKey(data: bytes))
        return Data(mac).syncHex
    }
}

struct SyncLink: Codable {
    let room: String
    let token: String
    let key: Data
    var id: String { Data(token.utf8).sha256.syncHex }
    var cipher: SyncKey { SyncKey(bytes: key) }

    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.flux.ios.sync",
        kSecAttrAccount as String: "device"
    ]

    static func load() throws -> Self? {
        var request = query
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw SyncFailure.storage }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    func save() throws {
        var request = Self.query
        request[kSecValueData as String] = try JSONEncoder().encode(self)
        request[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(request as CFDictionary, nil) == errSecSuccess else { throw SyncFailure.storage }
    }

    static func erase() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SyncFailure.storage }
    }
}
