// Writes made-up sample data for screenshots to ~/Library/Application Support/MintSIP Demo.
// Usage: swift tools/make-demo.swift && MINTSIP_DEMO=1 dist/MintSIP.app/Contents/MacOS/MintSIP
//        (MINTSIP_DEMO=call shows a call in progress). Every name and number here is fictional.
import Foundation

let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("MintSIP Demo", isDirectory: true)
try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

func write(_ name: String, _ value: Any) {
    let data = try! JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted])
    try! data.write(to: dir.appendingPathComponent(name))
}

let appearance = CommandLine.arguments.contains("dark") ? 2 : 1
write("settings.json", [
    "appearance": appearance,
    "account": ["label": "Office", "server": "sip.example.com", "username": "200", "displayName": "Alex Morgan"],
])

let contacts: [(String, String, Bool)] = [
    ("Reception", "100", true), ("Sam Taylor", "201", true), ("Priya Patel", "202", false),
    ("Ben Carter", "203", false), ("Mia Wilson", "204", false), ("Leo Nguyen", "205", false),
    ("Support Line", "300", false), ("Warehouse", "310", false),
]
write("contacts.json", contacts.map { ["id": UUID().uuidString, "name": $0.0, "number": $0.1, "presence": true, "starred": $0.2] })

let now = Date().timeIntervalSinceReferenceDate
let calls: [(String, String, String, Double, Double)] = [   // name, number, direction, minutes ago, seconds long
    ("Sam Taylor", "201", "outgoing", 12, 245), ("Reception", "100", "incoming", 48, 62),
    ("", "035550147", "missed", 95, 0), ("Priya Patel", "202", "incoming", 180, 610),
    ("Support Line", "300", "outgoing", 1500, 128), ("Ben Carter", "203", "missed", 1620, 0),
    ("Mia Wilson", "204", "outgoing", 2900, 1830),
]
write("calls.json", calls.map {
    ["id": UUID().uuidString, "name": $0.0, "number": $0.1, "direction": $0.2,
     "date": now - $0.3 * 60, "duration": $0.4, "info": "200 OK"]
})
print("Sample data written to \(dir.path)")
