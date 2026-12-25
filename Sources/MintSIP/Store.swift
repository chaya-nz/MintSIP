import Foundation
import Security

/// JSON files under ~/Library/Application Support/MintSIP, password in the Keychain.
enum Store {
    static let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Demo.active ? "MintSIP Demo"
                                    : Bundle.main.object(forInfoDictionaryKey: "MSDataFolder") as? String ?? "MintSIP",
                                    isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    static var logURL: URL { dir.appendingPathComponent("MintSIP_log.txt") }

    /// The log holds sign-in and encryption details, so it goes when logging is turned off.
    static func deleteLog() { try? FileManager.default.removeItem(at: logURL) }

    /// Saved keys are overlaid on the defaults, so files written by older versions still load.
    static func load<T: Codable>(_ name: String, default def: T) -> T {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)) else { return def }
        if let v = try? JSONDecoder().decode(T.self, from: data) { return v }
        guard let base = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(def)) as? [String: Any],
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return def }
        let merged = merge(base, saved)
        guard let md = try? JSONSerialization.data(withJSONObject: merged),
              let v = try? JSONDecoder().decode(T.self, from: md) else { return def }
        return v
    }

    private static func merge(_ base: [String: Any], _ over: [String: Any]) -> [String: Any] {
        var out = base
        for (k, v) in over {
            if let b = base[k] as? [String: Any], let o = v as? [String: Any] { out[k] = merge(b, o) } else { out[k] = v }
        }
        return out
    }

    /// Atomic, so a failed write leaves the previous file intact.
    static func save<T: Encodable>(_ name: String, _ value: T, in folder: URL = dir) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = .prettyPrinted
        try enc.encode(value).write(to: folder.appendingPathComponent(name), options: .atomic)
    }
}

/// The Mac's trusted root certificates as a PEM bundle, for PJSIP's OpenSSL, which can't read the system trust store.
enum TLSRoots {
    static let url = Store.dir.appendingPathComponent("tls-roots.pem")

    // shortcut: system roots only, not CAs a user or company added to the Keychain; add SecTrustSettings certs if someone needs that.
    static func write() throws {
        var anchors: CFArray?
        let st = SecTrustCopyAnchorCertificates(&anchors)
        guard st == errSecSuccess, let certs = anchors as? [SecCertificate], !certs.isEmpty else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(st))
        }
        let pem = certs.map { c -> String in
            let b64 = (SecCertificateCopyData(c) as Data).base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
            return "-----BEGIN CERTIFICATE-----\n\(b64)\n-----END CERTIFICATE-----\n"
        }.joined()
        try Data(pem.utf8).write(to: url, options: .atomic)
    }
}

enum Keychain {
    private static let service = "nz.co.chaya.mintsip"

    static func password(for account: String) -> String {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecReturnData as String: true]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let d = out as? Data else { return "" }
        return String(decoding: d, as: UTF8.self)
    }

    /// Updates in place (or adds), so a failure never loses the stored password. Empty deletes it.
    static func setPassword(_ pw: String, for account: String) throws {
        guard !pw.isEmpty else { return try delete(account) }
        let q = query(account)
        var data: [String: Any] = [kSecValueData as String: Data(pw.utf8)]
        #if os(iOS)  // Stay on this phone: not in backups restored to another device.
        data[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        var st = SecItemUpdate(q as CFDictionary, data as CFDictionary)
        if st == errSecItemNotFound { st = SecItemAdd(q.merging(data) { $1 } as CFDictionary, nil) }
        guard st == errSecSuccess else { throw KeychainError(status: st) }
    }

    static func delete(_ account: String) throws {
        let st = SecItemDelete(query(account) as CFDictionary)
        guard st == errSecSuccess || st == errSecItemNotFound else { throw KeychainError(status: st) }
    }

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
}

struct KeychainError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? {
        "Keychain error: " + ((SecCopyErrorMessageString(status, nil) as String?) ?? "code \(status)")
    }
}

/// Screenshot mode: `MINTSIP_DEMO=1` (or `=call` for a call in progress) uses sample data from
/// ~/Library/Application Support/MintSIP Demo (see tools/make-demo.swift) and never connects to a server.
enum Demo {
    static let mode = ProcessInfo.processInfo.environment["MINTSIP_DEMO"] ?? ""
    static var active: Bool { !mode.isEmpty }
}

/// The app's display name, from Info.plist.
enum AppInfo {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "MintSIP"
}
