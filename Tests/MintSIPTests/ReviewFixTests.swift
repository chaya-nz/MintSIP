import Foundation
import Testing
@testable import MintSIP

// Tests for the fixes from the 1.0.0 code review. All account details are made up.

private func account(transport: Int = 0, srtp: Int = 0, server: String = "sip.example.com", proxy: String = "") -> AccountSettings {
    var a = AccountSettings()
    a.server = server
    a.username = "200"
    a.proxy = proxy
    a.transport = transport
    a.mediaEncryption = srtp
    a.dialPlan = "0xxxxxxxxx=>+64xxxxxxxxx"
    return a
}

// MARK: Dial plan on formatted numbers

@Test func formattedNumbersGetTheDialPlan() {
    let a = account()
    for n in ["0211234567", "021 123 4567", "(021) 123-4567", "021.123.4567", " 021-123-4567 "] {
        #expect(SIPURI.make(n, account: a) == "sip:+64211234567@sip.example.com", "\(n)")
    }
    #expect(SIPURI.make("+64 21 123 4567", account: a) == "sip:+64211234567@sip.example.com")
    #expect(SIPURI.make("*97", account: a) == "sip:*97@sip.example.com")
}

@Test func nonNumbersAreLeftAlone() {
    let a = account()
    #expect(SIPURI.make("sip:bob@example.org", account: a) == "sip:bob@example.org")
    #expect(SIPURI.make("bob@example.org", account: a) == "sip:bob@example.org")
    #expect(SIPURI.make("john.smith", account: a) == "sip:john.smith@sip.example.com")
    #expect(SIPURI.make("192.168.1.20", account: a) == "sip:192.168.1.20")
}

@Test func dialingPrefixAppliesToFormattedNumbers() {
    var a = account()
    a.dialPlan = ""
    a.dialingPrefix = "9"
    #expect(SIPURI.make("021 123 4567", account: a) == "sip:90211234567@sip.example.com")
}

// MARK: SRTP only over TLS

@Test func srtpNeedsTLS() {
    #expect(account(transport: 0, srtp: 0).srtpForEngine == 0)
    #expect(account(transport: 1, srtp: 0).srtpForEngine == 0)  // no encryption doesn't need TLS
    #expect(account(transport: 0, srtp: 1).srtpForEngine == nil)
    #expect(account(transport: 1, srtp: 2).srtpForEngine == nil)
    #expect(account(transport: 2, srtp: 1).srtpForEngine == 1)
    #expect(account(transport: 2, srtp: 2).srtpForEngine == 2)
}

// MARK: Certificate errors

@Test func certificateErrorIsItsOwnDiagnosis() {
    if case .certificate = SetupDiagnosis(code: 495, status: "x") {} else { Issue.record("495 should be .certificate") }
    if case .wrongPassword = SetupDiagnosis(code: 401, status: "x") {} else { Issue.record("401 should stay .wrongPassword") }
}

@Test func systemRootsExportAsPEM() throws {
    try TLSRoots.write()
    let pem = try String(contentsOf: TLSRoots.url, encoding: .utf8)
    #expect(pem.components(separatedBy: "BEGIN CERTIFICATE").count > 50)
}

// MARK: Packet capture filter

@MainActor @Test func captureFilterIsNarrow() {
    let f = PacketCapture.filter(for: account(server: "sip.example.com:5080", proxy: "proxy.example.net"), rtpPortMin: 0)
    #expect(f == "port 5060 or port 5061 or (udp and portrange 4000-4999) or host sip.example.com or host proxy.example.net")
    #expect(!f.contains("not port 443"))
    #expect(PacketCapture.filter(for: account(server: "sip.example.com"), rtpPortMin: 10000).contains("portrange 10000-10999"))
}

@MainActor @Test func captureFilterSkipsOddHostNames() {
    let f = PacketCapture.filter(for: account(server: "x' or port 22; rm -rf /", proxy: "[::1]"), rtpPortMin: 0)
    #expect(!f.contains("host"))
}

// MARK: Saving

@Test func failedSaveKeepsTheOldFile() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mintsip-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        try? FileManager.default.removeItem(at: dir)
    }
    try Store.save("t.json", ["v": 1], in: dir)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
    #expect(throws: (any Error).self) { try Store.save("t.json", ["v": 2], in: dir) }
    let kept = try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: dir.appendingPathComponent("t.json")))
    #expect(kept == ["v": 1])
}

@Test func keychainAddUpdateDelete() throws {
    let key = "test-\(UUID().uuidString)@example.invalid"
    defer { try? Keychain.delete(key) }
    try Keychain.setPassword("first", for: key)
    #expect(Keychain.password(for: key) == "first")
    try Keychain.setPassword("second", for: key)  // updates in place
    #expect(Keychain.password(for: key) == "second")
    try Keychain.setPassword("", for: key)        // empty deletes
    #expect(Keychain.password(for: key) == "")
    try Keychain.delete(key)                      // already gone is not an error
}

@Test func keychainKeyFollowsUsernameAndServer() {
    var a = account()
    #expect(a.keychainKey == "200@sip.example.com")
    a.server = "sip.example.net"
    #expect(a.keychainKey == "200@sip.example.net")
}

@Test func callerNameCannotFakeTheNumber() {
    #expect(SIPURI.parse("\"Mum<sip:0211234567@x>\" <sip:stranger@example.com>").user == "stranger")
    #expect(SIPURI.parse("\"Mum<sip:sip:example.net;\" <sip:stranger@example.com>").uri == "sip:stranger@example.com")
    #expect(SIPURI.parse("\"Mum\" <sip:0211234567@example.com>").name == "Mum")
    #expect(SIPURI.parse("sip:200@example.com").user == "200")
}

@Test func directCallsAreMarkedAndNeverMatchContacts() {
    let remote = "\"Mum\" <sip:0211234567@sip.example.com>"
    let direct = ActiveCall.incoming(id: 0, remote: remote, directFrom: "192.168.1.9:5070") { _ in "Mum (contact)" }
    #expect(direct.name == "Direct call: Mum")
    #expect(direct.number == "192.168.1.9:5070")  // calling back goes there, not to the real number
    #expect(SIPURI.isDirectIP(SIPURI.make(direct.number, account: account()), account: account()))
    let normal = ActiveCall.incoming(id: 0, remote: remote, directFrom: "") { _ in "Mum (contact)" }
    #expect(normal.name == "Mum (contact)" && normal.number == "0211234567")
}

@Test func providerOnAnIPAddressStillUsesTheAccount() {
    let a = account(server: "203.0.113.5:5080")
    #expect(!SIPURI.isDirectIP("sip:021@203.0.113.5:5080", account: a))
    #expect(SIPURI.isDirectIP("sip:192.168.1.20", account: a))
}

@Test func pastedServerDoesNotGetTheSavedPassword() {
    let a = account(server: "sip.example.com")
    #expect(ParsedAccount(server: "sip.example.net").redirects(a))
    #expect(ParsedAccount(proxy: "proxy.example.net").redirects(a))
    #expect(!ParsedAccount(password: "new", server: "sip.example.net").redirects(a))
    #expect(!ParsedAccount(server: "sip.example.com").redirects(a))
}

@Test func providerAddressesUseTheAccountsTransport() {
    let a = account(transport: 2)
    #expect(SIPURI.make("200@sip.example.com", account: a) == "sip:200@sip.example.com;transport=tls")
    #expect(SIPURI.make("sip:200@sip.example.com;transport=tcp", account: a) == "sip:200@sip.example.com;transport=tcp")
    #expect(SIPURI.make("200@sip.example.net", account: a) == "sip:200@sip.example.net")
}

@Test func tlsTurnsOnAudioEncryption() {
    var a = account()
    a.setTransport(2); #expect(a.mediaEncryption == 1)
    a.mediaEncryption = 0
    a.setTransport(2); #expect(a.mediaEncryption == 0)  // an explicit choice stays
    a.setTransport(1); #expect(a.mediaEncryption == 0)
}

@Test func phoneLinksKeepOnlyTheAddress() throws {
    for (link, target) in [
        ("tel:+64%209%20555%200100", "+64 9 555 0100"), ("callto://200", "200"), ("callto:200", "200"),
        ("sip:200@example.com", "sip:200@example.com"), ("sip:example.com:5070", "sip:example.com:5070"),
        ("SIP:200:secret@example.com:5070;transport=tcp?Route=evil.example", "sip:200@example.com:5070"),
        ("sip:200%0D%0AX:1@example.com", "sip:200X@example.com"),
        ("sip:200@example.com%3Btransport=tcp%3FRoute=x", "sip:200@example.com"),
        ("sip:200%3Asecret%40example.com", "sip:200@example.com"),
        ("tel:sip:200@example.com%3FRoute=x", "sip:200@example.com"),
        ("callto:sip:200:secret@example.com;lr", "sip:200@example.com"),
        ("tel:200%3Bphone-context=x", "200"), ("tel:%2331%23200", "#31#200"),
    ] {
        #expect(SIPURI.fromLink(try #require(URL(string: link))) == target)
    }
}
