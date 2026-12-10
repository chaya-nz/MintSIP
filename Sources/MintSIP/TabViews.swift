import SwiftUI

struct DialpadView: View {
    @EnvironmentObject var m: AppModel
    private let keys = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["*", "0", "#"]]
    private let sub = ["2": "ABC", "3": "DEF", "4": "GHI", "5": "JKL", "6": "MNO",
                       "7": "PQRS", "8": "TUV", "9": "WXYZ", "0": "+"]

    private var inCall: Bool { m.calls.contains { $0.state == .confirmed } }

    /// Name of the contact whose number matches what's been typed so far.
    private var matchedName: String? {
        let t = m.dialText.filter { !" -().".contains($0) }
        guard t.count >= 3 else { return nil }
        return m.contacts.first { $0.number.filter { !" -().".contains($0) } == t }?.name
            ?? m.contacts.first { $0.number.filter { !" -().".contains($0) }.hasPrefix(t) }.map { "\($0.name)?" }
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                TextField("Enter a number or SIP address", text: $m.dialText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 24, weight: .light))
                    .multilineTextAlignment(.center)
                    .onSubmit { m.dial(m.dialText) }
                if !m.dialText.isEmpty {
                    Button { m.dialText.removeLast() } label: { Image(systemName: "delete.left") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary).help("Delete")
                }
            }
            .padding(.horizontal, 12).padding(.top, 4)

            Text(matchedName ?? " ")
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                .padding(.bottom, 4)

            VStack(spacing: 9) {
                ForEach(keys, id: \.self) { row in
                    HStack(spacing: 22) {
                        ForEach(row, id: \.self) { k in
                            Button { press(k) } label: {
                                VStack(spacing: 0) {
                                    Text(k).font(.system(size: 26, weight: .regular))
                                    Text(sub[k] ?? " ").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(KeypadButtonStyle())
                        }
                    }
                }
            }

            HStack(spacing: 22) {
                Button {
                    if let last = m.history.first(where: { $0.direction == .outgoing }) { m.dial(last.number) }
                } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).font(.title3).help("Redial").disabled(m.history.isEmpty)
                    .frame(width: 64)
                Button { m.dial(m.dialText) } label: { Image(systemName: "phone.fill") }
                    .buttonStyle(CircleActionStyle(color: .green))
                    .keyboardShortcut(.return, modifiers: [])
                    .disabled(m.dialText.isEmpty)
                    .help("Call")
                Group {
                    if !m.settings.account.voicemailNumber.isEmpty {
                        Button { m.dial(m.settings.account.voicemailNumber) } label: { Image(systemName: "recordingtape") }
                            .buttonStyle(.borderless).font(.title3).help("Voicemail")
                    } else { Color.clear }
                }.frame(width: 64, height: 1)
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func press(_ k: String) {
        if inCall { m.dtmf(k) }
        m.dialText += k
    }
}

/// Contacts as an always-visible column of speed-dial keys, like a SIP desk phone's
/// expansion (sidecar) module. The lamp shows presence; click a key to call.
struct ExpansionModule: View {
    @EnvironmentObject var m: AppModel
    @State private var search = ""
    @State private var editing: Contact?

    private var filtered: [Contact] {
        let list = m.contacts.sorted { ($0.starred ? 0 : 1, $0.name.lowercased()) < ($1.starred ? 0 : 1, $1.name.lowercased()) }
        return search.isEmpty ? list : list.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.number.contains(search)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Contacts").font(.headline)
                Spacer()
                Menu {
                    Button("Import CSV…", action: importCSV)
                    Button("Export CSV…", action: exportCSV)
                } label: { Image(systemName: "square.and.arrow.up.on.square") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Import / Export")
                Button { editing = Contact(name: "", number: "") } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless).help("Add Contact")
            }
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 8)

            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $search).textFieldStyle(.plain)
            }
            .padding(6).background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            .padding(.horizontal, 10).padding(.bottom, 8)

            if filtered.isEmpty {
                EmptyState(search.isEmpty ? "No Contacts" : "No Results",
                                       systemImage: "person.2",
                                       description: Text(search.isEmpty ? "Click + to add a contact." : ""))
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(filtered) { c in key(c) }
                    }
                    .padding(.horizontal, 10).padding(.bottom, 10)
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
        .sheet(item: $editing) { c in
            ContactEditor(contact: c) { saved in
                if m.contacts.contains(where: { $0.id == saved.id }) { m.updateContact(saved) } else { m.addContact(saved) }
                editing = nil
            } cancel: { editing = nil }
        }
    }

    private func lamp(_ c: Contact) -> Color {
        guard c.presence else { return Color.secondary.opacity(0.25) }
        let number = SIPURI.parse(SIPURI.make(c.number, account: m.settings.account)).user
        if m.calls.contains(where: { $0.number == number && $0.state != .disconnected }) { return .red }
        return m.buddyOnline[c.id] == true ? .green : Color.secondary.opacity(0.25)
    }

    private func key(_ c: Contact) -> some View {
        let color = lamp(c)
        return Button { m.dial(c.number) } label: {
            HStack(spacing: 8) {
                Circle().fill(color).frame(width: 9, height: 9)
                    .shadow(color: color == .green || color == .red ? color.opacity(0.8) : .clear, radius: 3)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 3) {
                        Text(c.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        if c.starred { Image(systemName: "star.fill").font(.system(size: 8)).foregroundStyle(.yellow) }
                    }
                    Text(c.number).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "phone.fill").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(FeatureKeyStyle())
        .help("Call \(c.name)")
        .contextMenu {
            Button("Call") { m.dial(c.number) }
            if let active = m.calls.first(where: { $0.state == .confirmed }) {
                Button("Transfer Current Call Here") { m.transfer(active, to: c.number) }
            }
            Divider()
            Button("Edit…") { editing = c }
            Button(c.starred ? "Remove from Favorites" : "Add to Favorites") {
                var x = c; x.starred.toggle(); m.updateContact(x)
            }
            Divider()
            Button("Delete", role: .destructive) { m.deleteContact(c) }
        }
    }

    // Contacts.csv layout: name,number (the same as MicroSIP on Windows, so exports import directly)
    private func importCSV() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.commaSeparatedText, .plainText]
        guard p.runModal() == .OK, let url = p.url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        for line in text.split(whereSeparator: \.isNewline) {
            let f = line.split(separator: ",", omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            }
            guard f.count >= 2, !f[1].isEmpty, f[0].lowercased() != "name" else { continue }
            m.addContact(Contact(name: f[0], number: f[1]))
        }
    }

    private func exportCSV() {
        let p = NSSavePanel()
        p.nameFieldStringValue = "Contacts.csv"
        guard p.runModal() == .OK, let url = p.url else { return }
        let esc = { (s: String) in "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let body = (["name,number"] + m.contacts.map { esc($0.name) + "," + esc($0.number) }).joined(separator: "\n")
        try? body.write(to: url, atomically: true, encoding: .utf8)
    }
}

struct ContactEditor: View {
    @State var contact: Contact
    let save: (Contact) -> Void
    let cancel: () -> Void

    var body: some View {
        Form {
            TextField("Name", text: $contact.name)
            TextField("Number", text: $contact.number)
            Toggle("Show presence", isOn: $contact.presence)
            Toggle("Favorite", isOn: $contact.starred)
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save(contact) }.disabled(contact.number.isEmpty)
            }
        }
    }
}

struct HistoryView: View {
    @EnvironmentObject var m: AppModel
    @State private var filter = 0

    private var list: [CallRecord] {
        switch filter {
        case 1: return m.history.filter { $0.direction == .missed }
        case 2: return m.history.filter { $0.direction == .incoming }
        case 3: return m.history.filter { $0.direction == .outgoing }
        default: return m.history
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $filter) {
                    Text("All").tag(0); Text("Missed").tag(1); Text("Incoming").tag(2); Text("Outgoing").tag(3)
                }
                .pickerStyle(.segmented).labelsHidden()
                Button { m.history.removeAll() } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("Clear Recents").disabled(m.history.isEmpty)
            }
            .padding(10)

            if list.isEmpty {
                EmptyState("No Recent Calls", systemImage: "clock")
            } else {
                List(list) { r in
                    HStack(spacing: 10) {
                        Image(systemName: icon(r.direction))
                            .foregroundStyle(r.direction == .missed ? .red : .secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.name.isEmpty ? r.number : r.name)
                                .foregroundStyle(r.direction == .missed ? .red : .primary).lineLimit(1)
                            Text(r.duration > 0 ? "\(r.number) · \(formatDuration(r.duration))" : r.number)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Text(r.date, format: .relative(presentation: .named))
                            .font(.caption).foregroundStyle(.secondary)
                        Button { m.dial(r.number) } label: { Image(systemName: "phone") }
                            .buttonStyle(.borderless).help("Call")
                    }
                    .padding(.vertical, 2)
                    .help(r.info)
                    .contextMenu {
                        Button("Call") { m.dial(r.number) }
                        Button("Add to Contacts") { m.addContact(Contact(name: r.name.isEmpty ? r.number : r.name, number: r.number)) }
                        Button("Copy Number") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(r.number, forType: .string)
                        }
                        Divider()
                        Button("Delete", role: .destructive) { m.history.removeAll { $0.id == r.id } }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private func icon(_ d: CallDirection) -> String {
        switch d {
        case .incoming: return "phone.arrow.down.left"
        case .outgoing: return "phone.arrow.up.right"
        case .missed: return "phone.down"
        }
    }
}
