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

    static func save<T: Encodable>(_ name: String, _ value: T) {
        let enc = JSONEncoder()
        enc.outputFormatting = .prettyPrinted
        if let data = try? enc.encode(value) {
            try? data.write(to: dir.appendingPathComponent(name), options: .atomic)
        }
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

    static func setPassword(_ pw: String, for account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        guard !pw.isEmpty else { return }
        var add = q
        add[kSecValueData as String] = Data(pw.utf8)
        SecItemAdd(add as CFDictionary, nil)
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
