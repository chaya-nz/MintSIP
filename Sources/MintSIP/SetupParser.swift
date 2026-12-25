import Foundation

/// Account details pulled out of whatever a provider sent: a welcome email, a PDF's text,
/// a `sip:user:password@host` line. Providers use many names for the same thing, so each
/// field matches a list of common labels.
struct ParsedAccount: Equatable {
    var username = ""
    var password = ""
    var server = ""
    var authID = ""
    var proxy = ""
    var displayName = ""
    var transport: Int?          // 0 UDP, 1 TCP, 2 TLS

    var isEmpty: Bool { self == ParsedAccount() }

    /// Would send the saved password somewhere new without giving one of its own.
    func redirects(_ a: AccountSettings) -> Bool {
        password.isEmpty && !a.server.isEmpty
            && ((!server.isEmpty && server != a.server) || (!proxy.isEmpty && proxy != a.proxy))
    }
}

enum SetupParser {
    static func parse(_ text: String) -> ParsedAccount {
        var r = ParsedAccount()
        var number = ""   // "Phone number: …" is only used when no username label is found

        for raw in text.components(separatedBy: .newlines) {
            guard let (key, value) = splitLabel(raw), !value.isEmpty, !key.contains("voicemail") else { continue }
            if key.contains("password") || key.contains("secret") || key == "pass" || key == "pwd" {
                set(&r.password, value)
            } else if key.contains("auth") || key.contains("login") {
                set(&r.authID, value)
            } else if key.contains("proxy") {
                set(&r.proxy, cleanHost(value))
            } else if key.contains("display") || key.contains("calleridname") || key == "name" {
                set(&r.displayName, value)
            } else if key.contains("transport") || key.contains("protocol") {
                let v = value.lowercased()
                r.transport = v.contains("tls") ? 2 : v.contains("tcp") ? 1 : v.contains("udp") ? 0 : r.transport
            } else if ["server", "registrar", "domain", "host", "realm"].contains(where: key.contains) {
                set(&r.server, cleanHost(value))
            } else if ["username", "user", "userid", "sipuser", "sipid", "extension", "account", "accountid", "sipaccount"]
                        .contains(key) || key.hasSuffix("username") || key.hasSuffix("userid") {
                set(&r.username, value)
            } else if key.contains("number") || key == "did" {
                set(&number, value.filter { !" -().".contains($0) })
            }
        }

        // sip:user[:password]@host anywhere in the text.
        if let m = text.firstMatch(of: #/sips?:([^\s:@<>"]+)(?::([^\s@<>"]+))?@([A-Za-z0-9.\-]+(?::\d+)?)/#) {
            set(&r.username, String(m.1))
            if let pw = m.2 { set(&r.password, String(pw)) }
            set(&r.server, String(m.3))
        }

        // "user@host" typed into the username field.
        if let at = r.username.firstIndex(of: "@") {
            set(&r.server, cleanHost(String(r.username[r.username.index(after: at)...])))
            r.username = String(r.username[..<at])
        }
        if r.username.isEmpty { r.username = number }
        if r.username.isEmpty, !r.authID.isEmpty { r.username = r.authID }
        if r.authID == r.username { r.authID = "" }
        return r
    }

    /// "SIP Server: sip.example.com" → ("sipserver", "sip.example.com"). Accepts :, =, a tab or " - ".
    private static func splitLabel(_ line: String) -> (String, String)? {
        let l = line.trimmingCharacters(in: .whitespaces)
        var sep: Range<String.Index>?
        for s in [":", "=", "\t", " - ", " – "] {
            if let r = l.range(of: s), sep == nil || r.lowerBound < sep!.lowerBound { sep = r }
        }
        guard let sep else { return nil }
        let rawKey = l[..<sep.lowerBound]
        // A label is short; "sip:user@host" has no real label in front of the colon.
        guard !rawKey.isEmpty, rawKey.count <= 40, !["sip", "sips", "http", "https"].contains(rawKey.lowercased()) else { return nil }
        let key = rawKey.lowercased().filter(\.isLetter)
        let value = l[sep.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'“”‘’,;"))
        return (key, value)
    }

    /// Strips schemes and paths: "sip:pbx.example.com/" → "pbx.example.com".
    static func cleanHost(_ s: String) -> String {
        var h = s.trimmingCharacters(in: .whitespaces)
        for p in ["https://", "http://", "sips:", "sip:"] where h.lowercased().hasPrefix(p) { h.removeFirst(p.count) }
        if let slash = h.firstIndex(of: "/") { h = String(h[..<slash]) }
        if let space = h.firstIndex(of: " ") { h = String(h[..<space]) }
        return h
    }

    private static func set(_ field: inout String, _ value: String) {
        if field.isEmpty { field = value }
    }
}

/// Plain-English explanation of a registration result, for people who don't know SIP.
enum SetupDiagnosis {
    case success
    case wrongPassword, unknownUser, cantReach, serverNotFound, certificate, other(String)

    init(code: Int?, status: String) {
        switch code {
        case .some(200..<300): self = .success
        case 401, 403, 407: self = .wrongPassword
        case 404: self = .unknownUser
        case 495: self = .certificate  // MSIP_REG_CERT_ERROR
        case nil, 0, 408, 480, 504: self = .cantReach
        case -1, 502, 503: self = .serverNotFound
        default: self = .other(status.capitalized)
        }
    }

    var title: String {
        switch self {
        case .success: return "You're all set"
        case .wrongPassword: return "The password wasn't accepted"
        case .unknownUser: return "Your provider doesn't recognise that username"
        case .cantReach: return "MintSIP couldn't reach the server"
        case .serverNotFound: return "That server address didn't work"
        case .certificate: return "MintSIP couldn't confirm it's really your provider"
        case .other: return "Your provider said no"
        }
    }

    var advice: String {
        switch self {
        case .success: return "You can now make and receive calls. Type a number on the keypad and press Return to call."
        case .wrongPassword: return "Check the username and password against what your provider sent you. Passwords are case-sensitive, so watch for capital letters. Some providers also give a separate login or authentication ID — add it under More Options."
        case .unknownUser: return "The username is often your phone number, an account number or an extension. Check what your provider sent you."
        case .cantReach: return "Check the server address and your internet connection. Some networks block the usual connection method, so it's worth trying another way."
        case .serverNotFound: return "Check the server address for typos. It usually looks like sip.yourprovider.com."
        case .certificate: return "The secure connection's certificate didn't match the server address, or isn't trusted. Check the server address is exactly what your provider gave you. If it is, ask your provider which address to use for secure (TLS) connections."
        case .other(let s): return "The server replied “\(s)”. Check your details, or contact your provider and mention this message."
        }
    }
}
