import CPJSIP
import Foundation
import Testing
@testable import MintSIP

// Live TLS checks against public servers. They need the internet, so they only run when asked:
//   MINTSIP_NET_TESTS=1 swift test --filter TLSLive
// The account details are made up: a good certificate should get as far as the server refusing them.

nonisolated(unsafe) private var lastCode: Int32 = -1

private func register(_ server: String) async -> Int32 {
    lastCode = -1
    var a = msip_account()
    let strs = [server, "", "mintsip-test-\(UInt32.random(in: 0...UInt32.max))", "", "not-a-real-password", ""].map { strdup($0)! }
    defer { strs.forEach { free($0) } }
    a.server = UnsafePointer(strs[0]); a.proxy = UnsafePointer(strs[1]); a.username = UnsafePointer(strs[2])
    a.login = UnsafePointer(strs[3]); a.password = UnsafePointer(strs[4]); a.display_name = UnsafePointer(strs[5])
    a.transport = MSIP_TP_TLS
    a.srtp = MSIP_SRTP_OFF
    a.register_refresh = 300
    let acc = msip_account_add(&a)
    guard acc >= 0 else { return -2 }
    defer { msip_account_remove(acc) }
    for _ in 0..<80 where lastCode < 0 { try? await Task.sleep(for: .milliseconds(250)) }
    return lastCode
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MINTSIP_NET_TESTS"] != nil))
func tlsLiveCertificateChecks() async throws {
    try TLSRoots.write()
    let ca = strdup(TLSRoots.url.path)!, ua = strdup("MintSIPTest/1.0")!, empty = strdup("")!
    defer { free(ca); free(ua); free(empty) }
    var cfg = msip_config()
    cfg.user_agent = UnsafePointer(ua); cfg.stun_server = UnsafePointer(empty); cfg.log_path = UnsafePointer(empty)
    cfg.tls_ca_file = UnsafePointer(ca)
    var cb = msip_callbacks()
    cb.reg_state = { _, code, _ in if code != 0 { lastCode = code } }
    #expect(msip_start(&cfg, &cb) == 0)
    defer { msip_stop() }

    // Trusted certificate, matching name: TLS works and the SIP server answers (refusing the fake account).
    let good = await register("sip.linphone.org:5061")
    #expect(good != 495 && good / 100 == 4, "sip.linphone.org gave \(good)")

    for bad in ["self-signed.badssl.com:443", "expired.badssl.com:443",
                "wrong.host.badssl.com:443", "untrusted-root.badssl.com:443"] {
        let code = await register(bad)
        #expect(code == 495, "\(bad) gave \(code), expected a certificate error")
    }
}
