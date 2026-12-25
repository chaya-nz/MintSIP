import Foundation

// One SIP account. The password is kept in the Keychain, not here.
struct AccountSettings: Codable, Equatable {
    var label = ""
    var server = ""
    var proxy = ""
    var username = ""
    var domain = ""
    var authID = ""
    var displayName = ""
    var dialingPrefix = ""
    var dialPlan = ""
    var voicemailNumber = ""
    var transport = 0            // 0 UDP, 1 TCP, 2 TLS
    var mediaEncryption = 0      // 0 off, 1 optional, 2 mandatory
    var publishPresence = true
    var registerRefresh = 300
    var keepAlive = 15
    var rport = true
    var hideCID = false

    var isConfigured: Bool { !server.isEmpty && !username.isEmpty }
    /// Host used in SIP URIs: the domain if given, otherwise the server.
    var uriHost: String { domain.isEmpty ? server : domain }
    /// Keychain account name for this account's password.
    var keychainKey: String { username + "@" + server }
    /// SRTP mode to give the engine, or nil when encryption is on without TLS: SDES-SRTP keys travel in the
    /// signalling, so over UDP/TCP anyone on the network could read them.
    var srtpForEngine: Int? { mediaEncryption == 0 || transport == 2 ? mediaEncryption : nil }

    /// Changes the transport and moves audio encryption with it: on for TLS (if the provider supports it), off otherwise.
    mutating func setTransport(_ t: Int) {
        if t != 2 { mediaEncryption = 0 } else if transport != 2 { mediaEncryption = 1 }
        transport = t
    }
}

struct AppSettings: Codable, Equatable {
    var account = AccountSettings()
    /// Renamed from enableLocalAccount, which was on by default, so that existing installs start with it off too.
    var allowDirectCalls = false
    var stunServer = ""
    var enableSTUN = false
    var enableICE = false
    var sourcePort = 0
    var rtpPortMin = 0
    var vad = false
    var echoCancellation = true
    var enableLog = false
    var audioInputDevice = -1
    var audioOutputDevice = -1
    var micAmplification: Double = 1.0
    var speakerLevel: Double = 1.0
    var autoAnswer = false
    var autoAnswerDelay = 0
    var denyIncoming = false
    var forwarding = false
    var forwardingNumber = ""
    var forwardingDelay = 0
    var dnd = false
    var singleMode = false
    var autoRecording = false
    #if os(iOS)
    var recordingPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Recordings").path
    #else
    var recordingPath = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MintSIP").path
    #endif
    var soundEvents = true
    var bringToFrontOnIncoming = true
    var alwaysOnTop = false
    var appearance = 0          // 0 system, 1 light, 2 dark
    var cmdIncomingCall = ""     // shell command run on incoming call, %s = caller
    var cmdCallEnd = ""

}

struct Contact: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var number: String
    var presence = true
    var starred = false
}

enum CallDirection: String, Codable { case incoming, outgoing, missed }

struct CallRecord: Codable, Identifiable, Hashable {
    var id = UUID()
    var number: String
    var name: String
    var direction: CallDirection
    var date: Date
    var duration: TimeInterval
    var info: String
}

enum CallState: Int {
    case null = 0, calling, incoming, early, connecting, confirmed, disconnected

    var label: String {
        switch self {
        case .null: return "IDLE"
        case .calling: return "CALLING"
        case .incoming: return "INCOMING"
        case .early: return "RINGING"
        case .connecting: return "CONNECTING"
        case .confirmed: return "CONNECTED"
        case .disconnected: return "ENDED"
        }
    }
}

struct ActiveCall: Identifiable, Equatable {
    let id: Int32
    var remote: String
    var number: String
    var name: String
    var incoming: Bool
    var state: CallState = .null
    var reason = ""
    var connectedAt: Date?
    var started = Date()
    var onHold = false
    var muted = false
    var recording = false
    var inConference = false
    /// Didn't come from the provider: anyone who can reach this device may be calling, under any name.
    var direct = false
    /// The other side put us on hold; our own hold is `onHold`.
    var heldByThem = false
    /// Is the audio encrypted? nil until there is audio.
    var encrypted: Bool?

    /// A direct caller can claim any name and number, so it never gets a contact's name, and its number is the
    /// address it really came from (`directFrom`, "" for the provider's calls). Calling back goes there.
    static func incoming(id: Int32, remote: String, directFrom: String, contactName: (String) -> String?) -> ActiveCall {
        let p = SIPURI.parse(remote)
        var c = ActiveCall(id: id, remote: remote, number: p.user, name: contactName(p.user) ?? p.name,
                           incoming: true, state: .incoming)
        if !directFrom.isEmpty {
            c.direct = true
            c.number = directFrom
            c.name = p.name.isEmpty ? "Direct call" : "Direct call: \(p.name)"
        }
        return c
    }
}

enum SIPURI {
    /// Parses `"Name" <sip:user@host>` into (name, user, full uri).
    static func parse(_ s: String) -> (name: String, user: String, uri: String) {
        var name = ""
        var uri = s
        // The last "<": the caller writes the name, and can put a fake address in it.
        if let lt = s.lastIndex(of: "<"), let gt = s.lastIndex(of: ">"), lt < gt {
            name = s[..<lt].trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            uri = String(s[s.index(after: lt)..<gt])
        }
        var user = uri
        for p in ["sips:", "sip:", "tel:"] where user.hasPrefix(p) { user.removeFirst(p.count) }
        if let at = user.firstIndex(of: "@") { user = String(user[..<at]) }
        if let semi = user.firstIndex(of: ";") { user = String(user[..<semi]) }
        return (name, user, uri)
    }

    /// What to put in the dial field for a sip:, tel: or callto: link. Links are untrusted, so a SIP address
    /// keeps only user@host[:port]: no password, parameters or headers.
    static func fromLink(_ url: URL) -> String {
        // Decode before cutting, or an encoded "?" or ";" would come back as a real one afterwards.
        let raw = url.absoluteString
        let banned = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "<>\""))
        var s = String(String.UnicodeScalarView((raw.removingPercentEncoding ?? raw).unicodeScalars.filter { !banned.contains($0) }))
        var scheme = ""
        while let p = ["callto://", "callto:", "tel:", "sips:", "sip:"].first(where: { s.lowercased().hasPrefix($0) }) {
            s.removeFirst(p.count)
            if p.hasPrefix("sip") { scheme = p }
        }
        s = String(s.prefix { $0 != "?" })
        let at = s.lastIndex(of: "@")
        let user = at.map { s[..<$0].prefix { $0 != ":" && $0 != ";" } + "@" } ?? ""
        let host = (at.map { s[s.index(after: $0)...] } ?? s[...]).prefix { $0 != ";" }
        return scheme + user + host
    }

    /// The host in a SIP address or "host:port", without the port.
    static func host(_ uri: String) -> String {
        var host = uri
        if let at = host.lastIndex(of: "@") { host = String(host[host.index(after: at)...]) }
        else { for p in ["sips:", "sip:"] where host.hasPrefix(p) { host.removeFirst(p.count) } }
        return String(host.prefix { $0 != ":" && $0 != ";" })
    }

    static func isDirectIP(_ uri: String) -> Bool {
        let parts = host(uri).split(separator: ".")
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }

    /// An IP address that isn't the provider's own, so the call goes straight there without the account.
    static func isDirectIP(_ uri: String, account a: AccountSettings) -> Bool {
        isDirectIP(uri) && ![a.server, a.domain, a.proxy].map(host).contains(host(uri))
    }

    /// Turns what the user typed into a SIP URI for the configured account.
    static func make(_ input: String, account: AccountSettings) -> String {
        var t = input.trimmingCharacters(in: .whitespaces)
        if t.contains("@"), !t.hasPrefix("sip:"), !t.hasPrefix("sips:") { t = "sip:" + t }
        let tp = ["", ";transport=tcp", ";transport=tls"][account.transport]
        if t.hasPrefix("sip:") || t.hasPrefix("sips:") {
            // The provider's own addresses use the account's transport; over TLS a call is refused without it.
            let ours = [account.server, account.domain].map(host).contains { !$0.isEmpty && $0.lowercased() == host(t).lowercased() }
            return ours && !t.contains("transport=") && !t.contains("?") ? t + tp : t
        }
        if isDirectIP("sip:" + t) || account.uriHost.isEmpty { return "sip:" + t }
        // Phone numbers are often pasted with spaces, dashes, dots or brackets: strip those first.
        let digits = t.filter { !" -().".contains($0) }
        if !digits.isEmpty, digits.allSatisfy({ "0123456789+*#".contains($0) }) {
            t = DialPlan.apply(account.dialPlan, to: digits)
            if !account.dialingPrefix.isEmpty { t = account.dialingPrefix + t }
        }
        return "sip:\(t)@\(account.uriHost)\(tp)"
    }
}

/// Minimal dial plan: rules separated by `|`, each `match=>replace`,
/// where `x` in the match is any digit, e.g. `0xxxxxxxxx=>+61xxxxxxxxx`.
enum DialPlan {
    static func apply(_ plan: String, to number: String) -> String {
        for rule in plan.split(separator: "|") {
            let parts = rule.components(separatedBy: "=>")
            guard parts.count == 2 else { continue }
            let pattern = "^" + NSRegularExpression.escapedPattern(for: parts[0])
                .replacingOccurrences(of: "x", with: "([0-9])") + "$"
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: number, range: NSRange(number.startIndex..., in: number))
            else { continue }
            var groups = (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: number).map { String(number[$0]) } }
            var out = ""
            for c in parts[1] {
                if c == "x", !groups.isEmpty { out += groups.removeFirst() } else { out.append(c) }
            }
            return out
        }
        return number
    }
}

/// Incoming audio quality for one call, from RTP statistics.
struct LineQuality: Equatable {
    var totalPackets = 0, totalLost = 0, jitterMs = 0
    /// Packet loss over the most recent sample window, in percent.
    var recentLossPercent = 0.0
    private var lastPackets = 0, lastLost = 0

    mutating func update(packets: Int, lost: Int, jitterMs: Int) {
        let dp = packets - lastPackets, dl = lost - lastLost
        recentLossPercent = dp + dl > 0 ? 100 * Double(max(dl, 0)) / Double(dp + max(dl, 0)) : 0
        lastPackets = packets; lastLost = lost
        totalPackets = packets; totalLost = lost
        self.jitterMs = jitterMs
    }

    var totalLossPercent: Double { totalPackets + totalLost > 0 ? 100 * Double(totalLost) / Double(totalPackets + totalLost) : 0 }

    /// good below 1% loss, fair up to 5%, poor above (or very high jitter).
    var rating: String {
        if recentLossPercent > 5 || jitterMs > 80 { return "poor" }
        if recentLossPercent > 1 || jitterMs > 40 { return "fair" }
        return "good"
    }
}
