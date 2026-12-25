import AVFoundation
import SwiftUI

struct AccountView: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var a = AccountSettings()
    @State private var pw = ""
    @State private var showPw = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Account") {
                    TextField("Account Name", text: $a.label)
                    TextField("SIP Server", text: $a.server, prompt: Text("sip.example.com"))
                    TextField("SIP Proxy", text: $a.proxy, prompt: Text("Optional"))
                    TextField("Username", text: $a.username)
                    TextField("Domain", text: $a.domain, prompt: Text("Same as server"))
                    TextField("Login", text: $a.authID, prompt: Text("Same as username"))
                    HStack {
                        Group {
                            if showPw { TextField("Password", text: $pw) } else { SecureField("Password", text: $pw) }
                        }
                        Button { showPw.toggle() } label: { Image(systemName: showPw ? "eye.slash" : "eye") }
                            .buttonStyle(.borderless).help(showPw ? "Hide Password" : "Show Password")
                    }
                    TextField("Display Name", text: $a.displayName, prompt: Text("Optional"))
                }
                Section {
                    TextField("Voicemail Number", text: $a.voicemailNumber)
                    TextField("Dialing Prefix", text: $a.dialingPrefix)
                    TextField("Dial Plan", text: $a.dialPlan, prompt: Text("0xxxxxxxxx=>+61xxxxxxxxx"))
                } header: { Text("Dialing") } footer: {
                    Text("Dial plan rules are separated by |. In a rule, x matches any digit.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Network") {
                    Picker("Transport", selection: Binding(get: { a.transport }, set: { a.setTransport($0) })) {
                        Text("UDP").tag(0); Text("TCP").tag(1); Text("TLS").tag(2)
                    }
                    Picker("Media Encryption", selection: $a.mediaEncryption) {
                        Text("Disabled").tag(0); Text("SRTP Optional").tag(1); Text("SRTP Mandatory").tag(2)
                    }
                    .disabled(a.transport != 2)
                    .help(a.transport == 2 ? "Encrypts call audio" : "Needs Transport set to TLS, so the encryption keys aren't sent in the clear")
                    Stepper("Register Refresh: \(a.registerRefresh) s", value: $a.registerRefresh, in: 30...3600, step: 30)
                    Stepper("Keep-Alive: \(a.keepAlive == 0 ? "Off" : "\(a.keepAlive) s")", value: $a.keepAlive, in: 0...300, step: 5)
                    Toggle("Allow IP Rewrite (rport)", isOn: $a.rport)
                    Toggle("Publish Presence", isOn: $a.publishPresence)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if m.saveAccount(a, password: pw) { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 460, height: 620)
        .onAppear { a = m.settings.account; pw = m.password }
    }
}

struct SettingsView: View {
    @EnvironmentObject var m: AppModel
    @EnvironmentObject var capture: PacketCapture
    @State private var s = AppSettings()

    var body: some View {
        TabView {
            Form {
                Section("Appearance") {
                    Picker("Theme", selection: $s.appearance) {
                        Text("System").tag(0); Text("Light").tag(1); Text("Dark").tag(2)
                    }
                    .pickerStyle(.segmented)
                }
                Section("Startup & Windows") {
                    Toggle("Bring window to front on incoming call", isOn: $s.bringToFrontOnIncoming)
                    Toggle("Keep window on top", isOn: $s.alwaysOnTop)
                    Toggle("Play sound events", isOn: $s.soundEvents)
                }
                Section {
                    TextField("On incoming call", text: $s.cmdIncomingCall, prompt: Text("Shell command"))
                    TextField("On call end", text: $s.cmdCallEnd, prompt: Text("Shell command"))
                } header: { Text("Run Commands") } footer: {
                    Text("Commands run with /bin/sh. The caller's number is passed as $1.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Diagnostics") {
                    Toggle("Enable log file", isOn: $s.enableLog)
                    if s.enableLog { Button("Show Log in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Store.logURL]) } }
                }
                Section {
                    LabeledContent("Packet capture") {
                        HStack {
                            if capture.running {
                                Text(ByteCountFormatter.string(fromByteCount: capture.bytes, countStyle: .file))
                                    .monospacedDigit().foregroundStyle(.secondary)
                            }
                            Button(capture.running ? "Stop" : "Start…") { m.toggleCapture() }
                            Button("Show Captures") { NSWorkspace.shared.open(PacketCapture.folder) }
                        }
                    }
                } footer: {
                    Text("Records SIP and RTP traffic to a .pcap file for Wireshark. Starting asks for an administrator password.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }

            Form {
                Section("Devices") {
                    Picker("Microphone", selection: $s.audioInputDevice) {
                        Text("System Default").tag(-1)
                        ForEach(m.audioDevices.filter { $0.inputs > 0 }) { Text($0.name).tag(Int($0.id)) }
                    }
                    Picker("Speaker", selection: $s.audioOutputDevice) {
                        Text("System Default").tag(-1)
                        ForEach(m.audioDevices.filter { $0.outputs > 0 }) { Text($0.name).tag(Int($0.id)) }
                    }
                }
                Section("Levels") {
                    LabeledContent("Microphone") {
                        Slider(value: $s.micAmplification, in: 0...3) {
                            EmptyView()
                        } minimumValueLabel: { Image(systemName: "mic") } maximumValueLabel: { Image(systemName: "mic.fill") }
                    }
                    LabeledContent("Speaker") {
                        Slider(value: $s.speakerLevel, in: 0...3) {
                            EmptyView()
                        } minimumValueLabel: { Image(systemName: "speaker") } maximumValueLabel: { Image(systemName: "speaker.wave.3") }
                    }
                }
                Section("Processing") {
                    Toggle("Echo cancellation", isOn: $s.echoCancellation)
                    Toggle("Voice activity detection", isOn: $s.vad)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Audio", systemImage: "speaker.wave.2") }

            Form {
                Section("Incoming Calls") {
                    Toggle("Auto answer", isOn: $s.autoAnswer)
                    if s.autoAnswer {
                        Stepper("Answer after \(s.autoAnswerDelay) s", value: $s.autoAnswerDelay, in: 0...60)
                    }
                    Toggle("Do not disturb", isOn: $s.dnd)
                    Toggle("Reject all incoming calls", isOn: $s.denyIncoming)
                    Toggle("Single call mode", isOn: $s.singleMode)
                }
                Section("Forwarding") {
                    Toggle("Forward calls", isOn: $s.forwarding)
                    if s.forwarding {
                        TextField("Forward to", text: $s.forwardingNumber)
                        Stepper(s.forwardingDelay == 0 ? "Forward immediately" : "Forward after \(s.forwardingDelay) s",
                                value: $s.forwardingDelay, in: 0...120, step: 5)
                    }
                }
                Section("Recording") {
                    Toggle("Record all calls automatically", isOn: $s.autoRecording)
                    LabeledContent("Save recordings to") {
                        HStack {
                            Text((s.recordingPath as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                            Button("Choose…", action: chooseRecordingFolder)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Calls", systemImage: "phone") }

            Form {
                Section("Ports") {
                    TextField("SIP source port", value: $s.sourcePort, format: .number.grouping(.never), prompt: Text("Any"))
                    TextField("RTP port start", value: $s.rtpPortMin, format: .number.grouping(.never), prompt: Text("Default"))
                }
                Section("NAT Traversal") {
                    Toggle("Use STUN", isOn: $s.enableSTUN)
                    if s.enableSTUN { TextField("STUN server", text: $s.stunServer, prompt: Text("stun.example.com")) }
                    Toggle("Use ICE", isOn: $s.enableICE)
                }
                Section {
                    Toggle("Allow direct calls", isOn: $s.enableLocalAccount)
                } footer: {
                    Text("Call IP addresses without a provider, and let other phones ring this Mac directly. Those calls are marked “Direct call” and are never answered or forwarded automatically.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Network", systemImage: "network") }
        }
        .frame(width: 520, height: 500)
        .onAppear { m.refreshAudioDevices(); s = m.settings }
        // macOS settings apply as you change them, no Save button.
        .onChange(of: s) { old, new in apply(old: old, new: new) }
    }

    private func apply(old: AppSettings, new: AppSettings) {
        var n = new
        n.account = m.settings.account
        let needsRestart = n.sourcePort != m.settings.sourcePort || n.rtpPortMin != m.settings.rtpPortMin
            || n.enableSTUN != m.settings.enableSTUN || n.stunServer != m.settings.stunServer
            || n.enableICE != m.settings.enableICE || n.vad != m.settings.vad
            || n.echoCancellation != m.settings.echoCancellation || n.enableLog != m.settings.enableLog
            || n.enableLocalAccount != m.settings.enableLocalAccount
        let audioChanged = n.audioInputDevice != m.settings.audioInputDevice || n.audioOutputDevice != m.settings.audioOutputDevice
            || n.micAmplification != m.settings.micAmplification || n.speakerLevel != m.settings.speakerLevel
        m.settings = n
        if needsRestart { restartDebounced() } else if audioChanged { m.applyAudio() }
        applyWindowLevel(n.alwaysOnTop)
        applyAppearance(n.appearance)
    }

    // Typing a STUN server or port shouldn't restart the SIP stack on every keystroke.
    @State private var restartWork: DispatchWorkItem?
    private func restartDebounced() {
        restartWork?.cancel()
        let w = DispatchWorkItem { AppModel.shared.restart() }
        restartWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    private func chooseRecordingFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        if p.runModal() == .OK, let url = p.url { s.recordingPath = url.path }
    }
}

@MainActor func applyAppearance(_ mode: Int) {
    NSApp.appearance = mode == 1 ? NSAppearance(named: .aqua) : mode == 2 ? NSAppearance(named: .darkAqua) : nil
}

@MainActor func applyWindowLevel(_ onTop: Bool) {
    for w in NSApp.windows where w.identifier?.rawValue.contains("main") == true || w.title == AppInfo.name {
        w.level = onTop ? .floating : .normal
    }
}
