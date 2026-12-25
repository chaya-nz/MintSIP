import SwiftUI

/// Guided account setup for people who've never heard of SIP: paste what the provider sent,
/// check the boxes, press Connect, and get a plain-English answer if it doesn't work.
struct SetupWizard: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow

    private enum Step { case welcome, details, connecting, result }
    @State private var step: Step = .welcome
    @State private var a = AccountSettings()
    @State private var pw = ""
    @State private var showPw = false
    @State private var pasted = ""
    @State private var filledFromPaste = false
    @State private var showMore = false
    @State private var diagnosis: SetupDiagnosis = .success
    @State private var connectTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .welcome: welcome
                case .details: details
                case .connecting: connecting
                case .result: result
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 520, height: 600)
        .onAppear {
            a = m.settings.account
            pw = m.password
            if a.isConfigured { step = .details }
            showMore = !a.authID.isEmpty || !a.proxy.isEmpty || !a.domain.isEmpty || a.transport != 0
        }
        .onDisappear { connectTask?.cancel() }
    }

    // MARK: Welcome

    private var welcome: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text("Welcome to \(AppInfo.name)").font(.largeTitle.weight(.semibold))
            Text("To make and receive calls, \(AppInfo.name) connects to your phone account with a VoIP provider — your phone company, your office phone system, or an internet calling service.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 400)
            VStack(alignment: .leading, spacing: 10) {
                bullet("envelope", "Find the setup details your provider sent you. They're usually in a welcome email or on their website, under “SIP settings”.")
                bullet("doc.on.clipboard", "Copy them and paste them in on the next screen. \(AppInfo.name) fills in the rest.")
                bullet("checkmark.circle", "Press Connect and you're ready to call.")
            }
            .frame(maxWidth: 400)
            .padding(.top, 6)
            Spacer()
            HStack {
                Button("Not Now") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Set Up My Account") { step = .details }.keyboardShortcut(.defaultAction).controlSize(.large)
            }
        }
        .padding(28)
    }

    private func bullet(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(.tint).frame(width: 26)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Details

    private var details: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextEditor(text: $pasted)
                        .font(.callout)
                        .frame(height: 70)
                        .overlay(alignment: .topLeading) {
                            if pasted.isEmpty {
                                Text("Paste your provider's setup email or details here")
                                    .foregroundStyle(.tertiary).padding(.leading, 5).allowsHitTesting(false)
                            }
                        }
                        .onChange(of: pasted) { _, new in fill(from: new) }
                    if filledFromPaste {
                        Label("Filled in from what you pasted. Check the boxes below.", systemImage: "checkmark.circle.fill")
                            .font(.callout).foregroundStyle(.green)
                    }
                } header: {
                    Text("Easiest: paste the details")
                }

                Section {
                    field("Username or phone number", text: $a.username, prompt: "e.g. 6491234567",
                          help: "Also called SIP username, user ID or extension.")
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Group {
                                if showPw { TextField("Password", text: $pw) } else { SecureField("Password", text: $pw) }
                            }
                            Button { showPw.toggle() } label: { Image(systemName: showPw ? "eye.slash" : "eye") }
                                .buttonStyle(.borderless).help(showPw ? "Hide Password" : "Show Password")
                        }
                        Text("Also called SIP password or secret. Saved securely in your Keychain.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    field("Server address", text: $a.server, prompt: "e.g. sip.yourprovider.com",
                          help: "Also called SIP server, domain, registrar or host.")
                    field("Your name", text: $a.displayName, prompt: "Optional",
                          help: "Shown to people you call, if your provider allows it.")
                } header: {
                    Text("Your account")
                }

                Section {
                    DisclosureGroup("More options (only if your provider mentions them)", isExpanded: $showMore) {
                        field("Login / authentication ID", text: $a.authID, prompt: "Same as username",
                              help: "Only if your provider gives one that's different from the username.")
                        field("Outbound proxy", text: $a.proxy, prompt: "None", help: "")
                        field("Domain", text: $a.domain, prompt: "Same as server", help: "")
                        Picker("Connection method", selection: $a.transport) {
                            Text("Standard (UDP)").tag(0); Text("TCP").tag(1); Text("Secure (TLS)").tag(2)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("All Settings…") { dismiss(); openWindow(id: "account") }
                    .help("Every account option, for people who know SIP")
                Spacer()
                Button("Connect") { connect() }
                    .keyboardShortcut(.defaultAction).controlSize(.large)
                    .disabled(a.username.trimmingCharacters(in: .whitespaces).isEmpty || a.server.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)
        }
    }

    private func field(_ title: String, text: Binding<String>, prompt: String, help: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            TextField(title, text: text, prompt: Text(prompt))
            if !help.isEmpty { Text(help).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func fill(from text: String) {
        let p = SetupParser.parse(text)
        guard !p.isEmpty else { filledFromPaste = false; return }
        if pw == m.password, p.redirects(m.settings.account) { pw = "" }
        if !p.username.isEmpty { a.username = p.username }
        if !p.password.isEmpty { pw = p.password }
        if !p.server.isEmpty { a.server = p.server }
        if !p.displayName.isEmpty { a.displayName = p.displayName }
        if !p.authID.isEmpty { a.authID = p.authID; showMore = true }
        if !p.proxy.isEmpty { a.proxy = p.proxy; showMore = true }
        if let t = p.transport { a.setTransport(t); if t != 0 { showMore = true } }
        filledFromPaste = true
    }

    // MARK: Connecting

    private var connecting: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large)
            Text("Connecting to \(a.server)…").font(.title3)
            Text("This usually takes a few seconds.").foregroundStyle(.secondary)
            Button("Cancel") { connectTask?.cancel(); step = .details }.padding(.top, 8)
        }
        .padding(28)
    }

    private func connect() {
        a.username = a.username.trimmingCharacters(in: .whitespaces)
        a.server = SetupParser.cleanHost(a.server)
        if a.label.isEmpty { a.label = a.server }
        // Audio encryption (SRTP) is only allowed over TLS, and used there whenever the provider supports it.
        a.mediaEncryption = a.transport == 2 ? max(1, a.mediaEncryption) : 0
        guard m.saveAccount(a, password: pw) else { return }
        step = .connecting
        connectTask?.cancel()
        connectTask = Task { @MainActor in
            // Give the old registration a moment to clear, then wait for a definite answer (up to ~15 s).
            try? await Task.sleep(for: .milliseconds(600))
            for _ in 0..<60 {
                if Task.isCancelled { return }
                if let code = m.lastRegCode, code != 0 { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            if Task.isCancelled { return }
            diagnosis = SetupDiagnosis(code: m.lastRegCode, status: m.regStatus)
            step = .result
        }
    }

    // MARK: Result

    private var result: some View {
        VStack(spacing: 16) {
            Spacer()
            if case .success = diagnosis {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(.green)
            } else {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 56)).foregroundStyle(.orange)
            }
            Text(diagnosis.title).font(.title.weight(.semibold)).multilineTextAlignment(.center)
            Text(diagnosis.advice).multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 420)
            if case .cantReach = diagnosis, a.transport < 2 {
                Button("Try Another Way") {
                    a.transport += 1
                    connect()
                }
                .help("Retry using \(a.transport == 0 ? "TCP" : "a secure (TLS) connection")")
            }
            Spacer()
            HStack {
                if case .success = diagnosis {
                    Spacer()
                    Button("Start Using \(AppInfo.name)") { dismiss() }.keyboardShortcut(.defaultAction).controlSize(.large)
                } else {
                    Button("Not Now") { dismiss() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Check My Details") { step = .details }.keyboardShortcut(.defaultAction).controlSize(.large)
                }
            }
        }
        .padding(28)
    }
}
