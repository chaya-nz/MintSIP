import AppKit
import CPJSIP
import Foundation

struct AudioDevice: Identifiable, Hashable {
    let id: Int32
    let name: String
    let inputs: Int32
    let outputs: Int32
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var settings: AppSettings { didSet { persist("settings.json", settings, "settings") } }
    @Published var contacts: [Contact] { didSet { persist("contacts.json", contacts, "contacts") } }
    @Published var history: [CallRecord] { didSet { persist("calls.json", history, "call history") } }
    @Published var calls: [ActiveCall] = []
    @Published var regStatus = "OFFLINE"
    @Published var registered = false
    @Published var online = true
    @Published var buddyOnline: [UUID: Bool] = [:]
    @Published var audioDevices: [AudioDevice] = []
    @Published var dialText = ""
    @Published var lastError: String?
    /// SIP status code of the latest registration attempt (nil while connecting, -1 if the account was rejected locally).
    @Published var lastRegCode: Int?
    /// Shows the guided account setup sheet.
    @Published var showSetup = false
    /// Incoming audio quality per call, refreshed every few seconds while connected.
    @Published var lineQuality: [Int32: LineQuality] = [:]
    private var qualityTimer: Timer?
    let capture = PacketCapture()

    private var started = false
    private var appliedCustomDevice = false
    private var accountID: Int32 = -1
    private var localAccountID: Int32 = -1
    private var buddyIDs: [Int32: UUID] = [:]
    private var ringer: NSSound?
    // pjsua keeps pointers into the strings it is given, so they must outlive the call.
    private var cStrings: [UnsafeMutablePointer<CChar>] = []

    private init() {
        settings = Store.load("settings.json", default: AppSettings())
        contacts = Store.load("contacts.json", default: [])
        history = Store.load("calls.json", default: [])
    }

    var password: String { Keychain.password(for: settings.account.keychainKey) }

    private func persist<T: Encodable>(_ file: String, _ value: T, _ what: String) {
        do { try Store.save(file, value) } catch { lastError = "Couldn't save your \(what): \(error.localizedDescription)" }
    }

    /// Saves the account and its password together. The password is stored under the new
    /// username@server first; the old entry is only removed once that worked. Returns false (and
    /// leaves everything as it was) if the Keychain refused.
    @discardableResult
    func saveAccount(_ a: AccountSettings, password pw: String) -> Bool {
        let oldKey = settings.account.keychainKey
        do {
            try Keychain.setPassword(pw, for: a.keychainKey)
            if oldKey != a.keychainKey { try? Keychain.delete(oldKey) }
        } catch {
            lastError = "Couldn't save your password: \(error.localizedDescription)"
            return false
        }
        settings.account = a
        restart()
        return true
    }

    // MARK: - Engine lifecycle

    func start() {
        guard !started else { return }
        if Demo.active { startDemo(); return }
        let s = settings
        var cfg = msip_config()
        cfg.user_agent = keep(AppInfo.name.replacingOccurrences(of: " ", with: "") + "/1.0")
        cfg.stun_server = keep(s.enableSTUN ? s.stunServer : "")
        cfg.log_path = keep(s.enableLog ? Store.logURL.path : "")
        if !s.enableLog { Store.deleteLog() }
        cfg.allow_direct = s.allowDirectCalls ? 1 : 0
        cfg.source_port = Int32(s.sourcePort)
        cfg.rtp_port_min = Int32(s.rtpPortMin)
        cfg.ice = s.enableICE ? 1 : 0
        cfg.vad = s.vad ? 1 : 0
        cfg.ec_tail_ms = s.echoCancellation ? 200 : 0
        do { try TLSRoots.write() } catch { lastError = "Couldn't load the Mac's trusted certificates, so secure (TLS) connections will fail: \(error.localizedDescription)" }
        cfg.tls_ca_file = keep(TLSRoots.url.path)

        var cb = msip_callbacks()
        cb.reg_state = { acc, code, reason in
            let r = str(reason)
            DispatchQueue.main.async { AppModel.shared.onReg(code: Int(code), reason: r) }
        }
        cb.incoming_call = { call, from, remote in
            let f = str(from), r = str(remote)
            DispatchQueue.main.async { AppModel.shared.onIncoming(call: call, directFrom: f, remote: r) }
        }
        cb.call_state = { call, state, code, reason, remote in
            let r = str(reason), u = str(remote)
            DispatchQueue.main.async {
                AppModel.shared.onCallState(call: call, state: Int(state), code: Int(code), reason: r, remote: u)
            }
        }
        cb.call_media = { call, _, hold, encrypted in
            DispatchQueue.main.async { AppModel.shared.update(call) { $0.onHold = hold == 1; $0.heldByThem = hold == 2; $0.encrypted = encrypted != 0 } }
        }
        cb.buddy_state = { buddy, isOnline, _ in
            DispatchQueue.main.async {
                let m = AppModel.shared
                if let id = m.buddyIDs[buddy] { m.buddyOnline[id] = isOnline != 0 }
            }
        }
        cb.transfer_status = { call, code, final in
            DispatchQueue.main.async {
                if final != 0 && code / 100 == 2 {
                    AppModel.shared.update(call) { $0.reason = "Call transfered successfully, disconnecting call" }
                    _ = msip_hangup(call, 0)
                }
            }
        }

        let rc = msip_start(&cfg, &cb)
        guard rc == 0 else { lastError = "SIP stack failed to start (\(rc))"; return }
        started = true
        startQualityMonitor()
        refreshAudioDevices()
        applyAudio()
        registerAccount()
        contacts.filter(\.presence).forEach(subscribe)
    }

    func stop() {
        guard started else { return }
        if Demo.active { started = false; return }
        stopRinging()
        msip_hangup_all()
        msip_stop()
        started = false
        accountID = -1
        localAccountID = -1
        buddyIDs = [:]
        buddyOnline = [:]
        calls = []
        registered = false
        regStatus = "OFFLINE"
        cStrings.forEach { free($0) }
        cStrings = []
    }

    func restart() { stop(); start() }

    /// Looks connected, with some contacts online, without touching the network.
    private func startDemo() {
        started = true
        registered = true
        regStatus = "ONLINE"
        for (i, c) in contacts.enumerated() where c.presence { buddyOnline[c.id] = i % 3 != 2 }
        if Demo.mode == "call", let c = contacts.first {
            calls = [ActiveCall(id: 0, remote: "sip:\(c.number)@example.com", number: c.number, name: c.name,
                                incoming: false, state: .confirmed, connectedAt: Date().addingTimeInterval(-127))]
        }
    }

    // MARK: - Line quality

    /// Samples RTP statistics for connected calls. Loss is measured over the last ~5 s so a bad patch shows quickly.
    private func startQualityMonitor() {
        qualityTimer?.invalidate()
        qualityTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            MainActor.assumeIsolated { AppModel.shared.sampleQuality() }
        }
    }

    private func sampleQuality() {
        for c in calls where c.state == .confirmed {
            var pkt: UInt32 = 0, lost: UInt32 = 0, jit: UInt32 = 0
            guard msip_call_rx_stats(c.id, &pkt, &lost, &jit) == 0 else { continue }
            var q = lineQuality[c.id] ?? LineQuality()
            q.update(packets: Int(pkt), lost: Int(lost), jitterMs: Int(jit))
            lineQuality[c.id] = q
        }
        lineQuality = lineQuality.filter { id, _ in calls.contains { $0.id == id } }
    }

    func toggleCapture() {
        if capture.running { capture.stop(); return }
        Task {
            do { try await capture.start() } catch { lastError = error.localizedDescription }
        }
    }

    private func keep(_ s: String) -> UnsafePointer<CChar> {
        let p = strdup(s)!
        cStrings.append(p)
        return UnsafePointer(p)
    }

    private func registerAccount() {
        let a = settings.account
        if settings.allowDirectCalls { localAccountID = msip_local_account_add() }
        guard a.isConfigured else {
            accountID = localAccountID
            regStatus = localAccountID >= 0 ? "LOCAL" : "NO ACCOUNT"
            return
        }
        lastRegCode = nil
        guard let srtp = a.srtpForEngine else {
            accountID = -1
            regStatus = "ENCRYPTION NEEDS TLS"
            lastRegCode = -1
            lastError = "Media encryption (SRTP) needs a secure TLS connection, or the encryption keys would be sent in the clear. In Account settings, set Transport to TLS or turn Media Encryption off."
            return
        }
        var acc = msip_account()
        acc.server = keep(a.server)
        acc.proxy = keep(a.proxy)
        acc.domain = keep(a.domain)
        acc.username = keep(a.username)
        acc.login = keep(a.authID)
        acc.password = keep(password)
        acc.display_name = keep(a.displayName)
        acc.transport = msip_transport(UInt32(a.transport))
        acc.srtp = msip_srtp(UInt32(srtp))
        acc.publish_presence = a.publishPresence ? 1 : 0
        acc.register_refresh = Int32(a.registerRefresh)
        acc.keepalive = Int32(a.keepAlive)
        acc.rport = a.rport ? 1 : 0
        accountID = msip_account_add(&acc)
        regStatus = accountID >= 0 ? "CONNECTING..." : "ACCOUNT ERROR"
        if accountID < 0 { lastRegCode = -1 }
    }

    func setOnline(_ on: Bool) {
        online = on
        if accountID >= 0 { _ = msip_account_set_online(accountID, on ? 1 : 0) }
    }

    func refreshAudioDevices() {
        var buf = [msip_audio_dev](repeating: msip_audio_dev(), count: 64)
        let n = msip_audio_devices(&buf, 64)
        audioDevices = buf.prefix(Int(n)).map { d in
            var d = d
            let name = withUnsafePointer(to: &d.name) {
                $0.withMemoryRebound(to: CChar.self, capacity: 128) { String(cString: $0) }
            }
            return AudioDevice(id: d.index, name: name, inputs: d.inputs, outputs: d.outputs)
        }
    }

    /// pjsua opens the default devices lazily per call; opening one now can block on the
    /// microphone permission prompt, so explicit choices are applied off the main thread.
    func applyAudio() {
        let cap = Int32(settings.audioInputDevice), play = Int32(settings.audioOutputDevice)
        msip_set_levels(Float(settings.micAmplification), Float(settings.speakerLevel))
        guard cap >= 0 || play >= 0 || appliedCustomDevice else { return }
        appliedCustomDevice = cap >= 0 || play >= 0
        DispatchQueue.global(qos: .userInitiated).async { _ = msip_set_audio_devices(cap, play) }
    }

    // MARK: - Actions

    @discardableResult
    func dial(_ input: String) -> Int32? {
        let t = input.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        guard accountID >= 0 else { lastError = "No account configured"; return nil }
        if settings.singleMode, !calls.isEmpty { lastError = "Single Call Mode: a call is already active"; return nil }
        let uri = SIPURI.make(t, account: settings.account)
        // Direct IP calls ("sip:1.2.3.4" or "user@1.2.3.4") go out through the local account.
        let direct = localAccountID >= 0 && SIPURI.isDirectIP(uri, account: settings.account)
        let id = msip_call(direct ? localAccountID : accountID, uri)
        guard id >= 0 else { lastError = "Invalid Number"; return nil }
        calls.removeAll { $0.id == id }  // an ended call that had the same id
        calls.append(ActiveCall(id: id, remote: uri, number: SIPURI.parse(uri).user,
                                name: contactName(for: SIPURI.parse(uri).user) ?? "", incoming: false, state: .calling))
        dialText = ""
        return id
    }

    func answer(_ call: ActiveCall) {
        stopRinging()
        // Answering a second call puts the others on hold.
        for c in calls where c.id != call.id && c.state == .confirmed && !c.onHold { hold(c, true) }
        _ = msip_answer(call.id, 200)
    }

    func hangup(_ call: ActiveCall) {
        _ = msip_hangup(call.id, call.incoming && call.state != .confirmed ? 603 : 0)
    }

    func hangupAll() { msip_hangup_all() }

    func hold(_ call: ActiveCall, _ on: Bool) {
        if msip_hold(call.id, on ? 1 : 0) == 0 { update(call.id) { $0.onHold = on } }
    }

    func mute(_ call: ActiveCall, _ on: Bool) {
        if msip_mute(call.id, on ? 1 : 0) == 0 { update(call.id) { $0.muted = on } }
    }

    func dtmf(_ digits: String) {
        let live = calls.filter { $0.state == .confirmed && !$0.onHold }
        guard let c = live.first(where: { !$0.heldByThem }) ?? live.first else { return }
        _ = msip_dtmf(c.id, digits)
    }

    func transfer(_ call: ActiveCall, to target: String) {
        let uri = SIPURI.make(target, account: settings.account)
        if msip_transfer(call.id, uri) != 0 { lastError = "Transfer failed" }
    }

    func attendedTransfer(_ call: ActiveCall, to other: ActiveCall) {
        if msip_transfer_attended(call.id, other.id) != 0 { lastError = "Attended transfer failed" }
    }

    func conference(_ on: Bool) {
        let live = calls.filter { $0.state == .confirmed }
        guard live.count >= 2 else { return }
        for c in live where c.onHold { hold(c, false) }
        var failed = false
        for i in 0..<live.count { for j in (i + 1)..<live.count { if msip_conference(live[i].id, live[j].id, on ? 1 : 0) != 0 { failed = true } } }
        if failed {
            lastError = "Couldn't merge the calls"
            if on { conference(false) }  // none merged rather than some
            return
        }
        for c in live { update(c.id) { $0.inConference = on } }
    }

    func toggleRecording(_ call: ActiveCall) {
        if call.recording {
            msip_record_stop(call.id)
            update(call.id) { $0.recording = false }
        } else if startRecording(call) {
            update(call.id) { $0.recording = true }
        }
    }

    private func startRecording(_ call: ActiveCall) -> Bool {
        let dir = URL(fileURLWithPath: settings.recordingPath)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let safe = call.number.filter { $0.isLetter || $0.isNumber || $0 == "+" }
        let path = dir.appendingPathComponent("\(f.string(from: Date()))_\(safe).wav").path
        return msip_record_start(call.id, path) == 0
    }

    // MARK: - Contacts

    func addContact(_ c: Contact) {
        contacts.append(c)
        if c.presence { subscribe(c) }
    }

    func updateContact(_ c: Contact) {
        guard let i = contacts.firstIndex(where: { $0.id == c.id }) else { return }
        unsubscribe(contacts[i].id)
        contacts[i] = c
        if c.presence { subscribe(c) }
    }

    func deleteContact(_ c: Contact) {
        unsubscribe(c.id)
        contacts.removeAll { $0.id == c.id }
    }

    private func subscribe(_ c: Contact) {
        guard started else { return }
        let id = msip_buddy_add(SIPURI.make(c.number, account: settings.account), 1)
        if id >= 0 { buddyIDs[id] = c.id }
    }

    private func unsubscribe(_ id: UUID) {
        for (b, cid) in buddyIDs where cid == id {
            msip_buddy_remove(b)
            buddyIDs[b] = nil
        }
        buddyOnline[id] = nil
    }

    func contactName(for number: String) -> String? {
        contacts.first { SIPURI.parse(SIPURI.make($0.number, account: settings.account)).user == number }?.name
    }

    // MARK: - Callbacks

    private func onReg(code: Int, reason: String) {
        registered = code / 100 == 2
        lastRegCode = code
        switch code {
        case 200..<300: regStatus = online ? "ONLINE" : "AWAY"
        case 401, 403, 407: regStatus = "INCORRECT PASSWORD"
        case Int(MSIP_REG_CERT_ERROR): regStatus = "CERTIFICATE ERROR: \(reason.uppercased())"
        case 0: regStatus = "OFFLINE"
        default: regStatus = "\(code) \(reason.uppercased())"
        }
    }

    private func onIncoming(call: Int32, directFrom: String, remote: String) {
        let s = settings
        let c = ActiveCall.incoming(id: call, remote: remote, directFrom: directFrom, contactName: contactName)
        calls.removeAll { $0.id == call }  // an ended call that had the same id
        if s.dnd || s.denyIncoming || (s.singleMode && !calls.isEmpty) {
            _ = msip_hangup(call, 486)
            addHistory(number: c.number, name: c.name, direction: .missed, duration: 0, info: "Busy Here")
            return
        }
        // Direct callers are strangers: never answer them automatically or tell them the forwarding number.
        if !c.direct, s.forwarding, !s.forwardingNumber.isEmpty, s.forwardingDelay == 0 {
            _ = msip_redirect(call, SIPURI.make(s.forwardingNumber, account: s.account))
            return
        }
        calls.append(c)
        let waiting = calls.contains { $0.id != call && $0.state == .confirmed }
        if waiting { play("ringing2") } else { startRinging() }
        if s.bringToFrontOnIncoming { NSApp.activate(ignoringOtherApps: true) }
        NSApp.requestUserAttention(.criticalRequest)
        runHook(s.cmdIncomingCall, number: c.number)

        if s.autoAnswer, !c.direct {
            after(s.autoAnswerDelay) { m in
                if let c = m.calls.first(where: { $0.id == call && $0.state == .incoming }) { m.answer(c) }
            }
        }
        if !c.direct, s.forwarding, !s.forwardingNumber.isEmpty, s.forwardingDelay > 0 {
            after(s.forwardingDelay) { m in
                if m.calls.contains(where: { $0.id == call && $0.state == .incoming }) {
                    m.stopRinging()
                    _ = msip_redirect(call, SIPURI.make(s.forwardingNumber, account: s.account))
                }
            }
        }
    }

    private func onCallState(call: Int32, state: Int, code: Int, reason: String, remote: String) {
        let st = CallState(rawValue: state) ?? .null
        guard let c = calls.first(where: { $0.id == call }) else { return }
        if st != .incoming && st != .null { stopRinging() }
        update(call) {
            $0.state = st
            $0.reason = reason
            if st == .confirmed, $0.connectedAt == nil { $0.connectedAt = Date() }
        }
        if st == .confirmed, c.connectedAt == nil, settings.autoRecording, startRecording(c) {
            update(call) { $0.recording = true }
        }
        guard st == .disconnected else { return }
        let ended = calls.first { $0.id == call } ?? c
        let dur = ended.connectedAt.map { Date().timeIntervalSince($0) } ?? 0
        let dir: CallDirection = ended.incoming ? (ended.connectedAt == nil ? .missed : .incoming) : .outgoing
        addHistory(number: ended.number, name: ended.name, direction: dir, duration: dur, info: "\(code) \(reason)")
        if ended.connectedAt != nil { play("hangup") }
        runHook(settings.cmdCallEnd, number: ended.number)
        // Keep the ended call visible briefly so the user sees the reason.
        after(2) { m in m.calls.removeAll { $0.id == call && $0.state == .disconnected } }
    }

    // MARK: - Helpers

    func update(_ id: Int32, _ f: (inout ActiveCall) -> Void) {
        if let i = calls.firstIndex(where: { $0.id == id }) { f(&calls[i]) }
    }

    private func after(_ seconds: Int, _ f: @escaping @MainActor (AppModel) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds)) { f(AppModel.shared) }
    }

    private func addHistory(number: String, name: String, direction: CallDirection, duration: TimeInterval, info: String) {
        history.insert(CallRecord(number: number, name: name, direction: direction, date: Date(),
                                  duration: duration, info: info), at: 0)
        if history.count > 500 { history.removeLast(history.count - 500) }
    }

    private func sound(_ name: String) -> NSSound? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav") else { return nil }
        return NSSound(contentsOf: url, byReference: true)
    }

    func play(_ name: String) {
        guard settings.soundEvents else { return }
        sound(name)?.play()
    }

    private func startRinging() {
        stopRinging()
        ringer = sound("ringtone")
        ringer?.loops = true
        ringer?.play()
    }

    func stopRinging() {
        ringer?.stop()
        ringer = nil
    }

    /// Runs a user-configured shell command; the caller number is passed as $1, never interpolated.
    private func runHook(_ cmd: String, number: String) {
        guard !cmd.isEmpty else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", cmd, "mintsip", number]
        try? p.run()
    }
}

private func str(_ p: UnsafePointer<CChar>?) -> String { p.map { String(cString: $0) } ?? "" }
