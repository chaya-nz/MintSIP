import SwiftUI

enum Tab: String, CaseIterable, Identifiable {
    case keypad = "Keypad", recents = "Recents"
    var id: Self { self }
}

struct MainView: View {
    @EnvironmentObject var m: AppModel
    @State private var tab: Tab = .keypad

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
        } detail: {
            HStack(spacing: 0) {
                PhonePane(tab: $tab)
                    .frame(minWidth: 340, maxWidth: .infinity)
                Divider()
                ExpansionModule()
                    .frame(width: 260)
            }
        }
        .frame(minWidth: 840, minHeight: 600)
        .onChange(of: m.dialText) { _, new in if !new.isEmpty { tab = .keypad } }  // e.g. an opened phone link
        .sheet(isPresented: $m.showSetup) { SetupWizard().environmentObject(m) }
        .alert(AppInfo.name, isPresented: Binding(get: { m.lastError != nil }, set: { if !$0 { m.lastError = nil } })) {
            Button("OK") { m.lastError = nil }
        } message: { Text(m.lastError ?? "") }
    }
}

/// Centre pane: live calls on top, then keypad / recents.
struct PhonePane: View {
    @EnvironmentObject var m: AppModel
    @Binding var tab: Tab

    var body: some View {
        VStack(spacing: 0) {
            if !m.calls.isEmpty {
                ScrollView { ActiveCallsPanel().padding(12) }
                    .frame(maxHeight: 280).fixedSize(horizontal: false, vertical: true)
                Divider()
            }
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 16).padding(.vertical, 10)

            Group {
                switch tab {
                case .keypad: DialpadView()
                case .recents: HistoryView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

/// Left sidebar: who you are, then desk-phone style feature keys with status lights.
struct Sidebar: View {
    @EnvironmentObject var m: AppModel
    @EnvironmentObject var capture: PacketCapture
    @Environment(\.openWindow) private var openWindow

    private var statusColor: Color {
        if !m.registered { return m.regStatus == "LOCAL" ? .blue : .red }
        return m.settings.dnd ? .purple : (m.online ? .green : .orange)
    }

    private var statusText: String {
        if m.registered && m.settings.dnd { return "Do Not Disturb" }
        if m.registered { return m.online ? "Available" : "Away" }
        return m.regStatus.capitalized
    }

    var body: some View {
        List {
            HStack(spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 34)).foregroundStyle(.secondary)
                    StatusDot(color: statusColor)
                        .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(accountName).font(.headline).lineLimit(1)
                    Text(statusText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if m.settings.account.isConfigured {
                        Text(m.settings.account.uriHost).font(.caption2).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
            .padding(.vertical, 6)
            .listRowSeparator(.hidden)

            Section("Status") {
                SidebarKey(title: "Away", icon: "moon.zzz", led: .orange, lit: !m.online,
                           help: "Show as Away to your contacts") { m.setOnline(!m.online) }
                SidebarKey(title: "Do Not Disturb", icon: "moon.fill", led: .red, lit: m.settings.dnd,
                           help: "Reject incoming calls as busy") { m.settings.dnd.toggle() }
                SidebarKey(title: "Auto Answer", icon: "phone.badge.checkmark", led: .green, lit: m.settings.autoAnswer,
                           help: "Answer incoming calls automatically") { m.settings.autoAnswer.toggle() }
                SidebarKey(title: "Forward Calls", icon: "arrowshape.turn.up.right", led: .yellow, lit: m.settings.forwarding,
                           detail: m.settings.forwarding && !m.settings.forwardingNumber.isEmpty ? m.settings.forwardingNumber : nil,
                           help: m.settings.forwardingNumber.isEmpty ? "Set the number in Settings › Calls" : "Forward to \(m.settings.forwardingNumber)") {
                    m.settings.forwarding.toggle()
                }
            }

            Section("Tools") {
                SidebarKey(title: capture.running ? "Stop Capture" : "Packet Capture", icon: "waveform.badge.magnifyingglass",
                           led: .red, lit: capture.running,
                           detail: capture.running ? ByteCountFormatter.string(fromByteCount: capture.bytes, countStyle: .file) : nil,
                           help: "Record SIP and RTP traffic to a .pcap file") { m.toggleCapture() }
                SidebarKey(title: "Captures Folder", icon: "folder", help: "Show saved .pcap files") {
                    NSWorkspace.shared.open(PacketCapture.folder)
                }
                if m.settings.enableLog {
                    SidebarKey(title: "View Log", icon: "doc.text.magnifyingglass", help: "Open the SIP log") {
                        NSWorkspace.shared.open(Store.logURL)
                    }
                }
            }

            Section("Setup") {
                SidebarKey(title: "Dark Mode", icon: "circle.lefthalf.filled", led: .blue, lit: isDark,
                           detail: m.settings.appearance == 0 ? "Following system" : nil,
                           help: "Switch between light and dark (Settings › General has System too)") {
                    m.settings.appearance = isDark ? 1 : 2
                    applyAppearance(m.settings.appearance)
                }
                SidebarKey(title: m.settings.account.isConfigured ? "Account" : "Set Up Account",
                           icon: m.settings.account.isConfigured ? "person.crop.circle" : "person.crop.circle.badge.plus",
                           led: m.settings.account.isConfigured ? nil : .orange, lit: !m.settings.account.isConfigured,
                           help: "Connect your phone account") { m.showSetup = true }
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
                .buttonStyle(.plain)
                SidebarKey(title: "Reconnect", icon: "arrow.triangle.2.circlepath", help: "Restart the SIP connection") { m.restart() }
            }
        }
        .listStyle(.sidebar)
    }

    @Environment(\.colorScheme) private var scheme
    private var isDark: Bool { m.settings.appearance == 2 || (m.settings.appearance == 0 && scheme == .dark) }

    private var accountName: String {
        let a = m.settings.account
        guard a.isConfigured else { return "No Account" }
        if !a.displayName.isEmpty { return a.displayName }
        return a.label.isEmpty ? a.username : a.label
    }
}

/// One sidebar row: icon, title, optional detail, and a status LED for toggles.
struct SidebarKey: View {
    let title: String
    let icon: String
    var led: Color? = nil
    var lit = false
    var detail: String? = nil
    var help = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Label {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title)
                        if let detail { Text(detail).font(.caption2.monospacedDigit()).foregroundStyle(.secondary) }
                    }
                } icon: { Image(systemName: icon) }
                Spacer(minLength: 4)
                if let led {
                    Circle().fill(lit ? led : Color.secondary.opacity(0.25)).frame(width: 8, height: 8)
                        .shadow(color: lit ? led.opacity(0.9) : .clear, radius: 3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct ActiveCallsPanel: View {
    @EnvironmentObject var m: AppModel
    @State private var transferFor: ActiveCall?
    @State private var transferTarget = ""

    var body: some View {
        VStack(spacing: 8) {
            ForEach(m.calls) { c in CallCard(call: c, onTransfer: { transferFor = c }) }
            if m.calls.filter({ $0.state == .confirmed }).count >= 2 {
                let conf = m.calls.contains { $0.inConference }
                Button(conf ? "Split Conference" : "Merge Calls", systemImage: "person.3") { m.conference(!conf) }
                    .buttonStyle(.bordered)
            }
        }
        .sheet(item: $transferFor) { c in TransferSheet(call: c, target: $transferTarget) { transferFor = nil } }
    }
}

struct TransferSheet: View {
    @EnvironmentObject var m: AppModel
    let call: ActiveCall
    @Binding var target: String
    let done: () -> Void

    var body: some View {
        let others = m.calls.filter { $0.id != call.id && $0.state == .confirmed }
        Form {
            Section("Transfer \(call.name.isEmpty ? call.number : call.name)") {
                TextField("Number or SIP address", text: $target)
            }
            if !others.isEmpty {
                Section("Attended transfer to a call in progress") {
                    ForEach(others) { o in
                        Button(o.name.isEmpty ? o.number : o.name, systemImage: "arrow.triangle.swap") {
                            m.attendedTransfer(call, to: o); done()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: done) }
            ToolbarItem(placement: .confirmationAction) {
                Button("Transfer") { m.transfer(call, to: target); target = ""; done() }.disabled(target.isEmpty)
            }
        }
    }
}

struct CallCard: View {
    @EnvironmentObject var m: AppModel
    let call: ActiveCall
    let onTransfer: () -> Void

    private var title: String { call.name.isEmpty ? call.number : call.name }

    private var subtitle: String {
        if call.state == .disconnected { return call.reason }
        if call.incoming && call.state == .incoming { return "Incoming call · \(call.number)" }
        var parts = [call.state.label.capitalized]
        if call.onHold { parts.append("On Hold") } else if call.heldByThem { parts.append("They put you on hold") }
        if call.muted { parts.append("Muted") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle.fill").font(.system(size: 36)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).lineLimit(1)
                    Text(subtitle).font(.caption).foregroundStyle(call.state == .disconnected ? .orange : .secondary).lineLimit(1)
                }
                Spacer()
                if call.state == .confirmed, let e = call.encrypted {
                    Image(systemName: e ? "lock.fill" : "lock.open")
                        .foregroundStyle(e ? .green : .secondary)
                        .help(e ? "Encrypted\(call.direct ? "" : " between you and your provider")" : "Not encrypted: others on the network could listen in")
                        .accessibilityLabel(e ? "Encrypted" : "Not encrypted")
                }
                if call.recording {
                    Image(systemName: "record.circle").foregroundStyle(.red).help("Recording")
                }
                if call.state == .confirmed, let q = m.lineQuality[call.id], q.rating != "good" {
                    Label(q.rating == "poor" ? "Poor line" : "Fair line", systemImage: "antenna.radiowaves.left.and.right.slash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(q.rating == "poor" ? .red : .orange)
                        .help(String(format: "%.0f%% of incoming audio lost in the last few seconds, %d ms jitter. Usually the network between you and your provider.", q.recentLossPercent, q.jitterMs))
                }
                if let t = call.connectedAt, call.state != .disconnected {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(formatDuration(ctx.date.timeIntervalSince(t))).font(.body.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            if call.incoming && call.state == .incoming {
                HStack(spacing: 28) {
                    Button { m.hangup(call) } label: { Image(systemName: "phone.down.fill") }
                        .buttonStyle(CircleActionStyle(color: .red)).help("Decline")
                    Button { m.answer(call) } label: { Image(systemName: "phone.fill") }
                        .buttonStyle(CircleActionStyle(color: .green)).help("Answer")
                }
            } else if call.state != .disconnected {
                HStack(spacing: 6) {
                    if call.state == .confirmed {
                        control(call.muted ? "mic.slash.fill" : "mic.fill", call.muted ? "Unmute" : "Mute", on: call.muted) { m.mute(call, !call.muted) }
                        control("pause.fill", call.onHold ? "Resume" : "Hold", on: call.onHold) { m.hold(call, !call.onHold) }
                        control("arrow.turn.up.right", "Transfer", on: false, action: onTransfer)
                        control("record.circle", call.recording ? "Stop Recording" : "Record", on: call.recording) { m.toggleRecording(call) }
                    }
                    Spacer()
                    Button { m.hangup(call) } label: { Label("End", systemImage: "phone.down.fill") }
                        .buttonStyle(.borderedProminent).tint(.red)
                }
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private func control(_ icon: String, _ help: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 18) }
            .buttonStyle(.bordered).tint(on ? .accentColor : nil).help(help)
    }
}
