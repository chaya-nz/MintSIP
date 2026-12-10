import AppKit
import Foundation

/// Start/stop a tcpdump capture of SIP + RTP traffic into a .pcap file.
/// BPF devices are root-only on macOS, so unless they are readable (e.g. Wireshark's
/// ChmodBPF is installed) the capture is started through the admin password prompt.
/// The root process runs until a user-owned flag file is removed, so stopping needs no prompt.
@MainActor
final class PacketCapture: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var file: URL?
    @Published private(set) var bytes: Int64 = 0

    private var flag: URL?
    private var poll: Timer?

    static let folder: URL = {
        // Application Support avoids a Documents/Desktop privacy prompt; Finder is opened on stop.
        let d = Store.dir.appendingPathComponent("Captures", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    // All UDP (SIP over UDP, RTP, DNS/SRV) except the noisy HTTPS/QUIC and mDNS, plus SIP over TCP/TLS.
    private static let filter = "(udp and not port 443 and not port 5353) or port 5060 or port 5061"

    func start() async throws {
        guard !running else { return }
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let out = Self.folder.appendingPathComponent("mintsip-\(f.string(from: Date())).pcap")
        let flag = Store.dir.appendingPathComponent("capture.running")
        FileManager.default.createFile(atPath: flag.path, contents: nil)

        let errLog = Self.folder.appendingPathComponent("tcpdump.log")
        let tcpdump = "/usr/sbin/tcpdump -i any -n -U -s 0 -Z \(q(NSUserName())) -w \(q(out.path)) \(q(Self.filter)) 2>\(q(errLog.path))"
        // Stop when the flag disappears, or when tcpdump dies on its own. tcpdump on macOS can sit
        // in a blocked pktap read after SIGTERM, so it is force-killed after 2 s; -U has already
        // written every packet, so nothing is lost. (nohup is avoided: it fails without a terminal.)
        let loop = "\(tcpdump) & P=$!; while [ -e \(q(flag.path)) ] && kill -0 $P 2>/dev/null; do sleep 1; done; "
            + "kill -TERM $P 2>/dev/null; sleep 2; kill -KILL $P 2>/dev/null"
        let detached = "/bin/sh -c \(q(loop)) >/dev/null 2>&1 &"

        let ok: Bool
        if FileManager.default.isReadableFile(atPath: "/dev/bpf0") {
            ok = await run("/bin/sh", ["-c", detached])
        } else {
            ok = await run("/usr/bin/osascript", [
                "-e", "on run argv", "-e", "do shell script (item 1 of argv) with administrator privileges",
                "-e", "end run", detached,
            ])
        }
        guard ok else {
            try? FileManager.default.removeItem(at: flag)
            throw CaptureError.cancelled
        }
        self.flag = flag
        file = out
        bytes = 0
        running = true
        poll = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { self.tick() }
        }
    }

    func stop(reveal: Bool = true) {
        guard running else { return }
        if let flag { try? FileManager.default.removeItem(at: flag) }
        poll?.invalidate()
        poll = nil
        running = false
        if reveal, let file {
            // Give tcpdump a moment to flush and exit before showing the file.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                NSWorkspace.shared.activateFileViewerSelecting([file])
            }
        }
    }

    private func tick() {
        guard let file else { return }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? nil
        bytes = size ?? 0
        // tcpdump couldn't start (or was killed): nothing appeared after a few seconds.
        if size == nil, let flag, let made = try? FileManager.default.attributesOfItem(atPath: flag.path)[.creationDate] as? Date,
           Date().timeIntervalSince(made) > 5 {
            stop(reveal: false)
            let detail = (try? String(contentsOf: Self.folder.appendingPathComponent("tcpdump.log"), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            AppModel.shared.lastError = "Packet capture failed to start" + (detail.isEmpty ? "" : ": \(detail)")
        }
    }

    private func run(_ exe: String, _ args: [String]) async -> Bool {
        await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
            p.terminationHandler = { cont.resume(returning: $0.terminationStatus == 0) }
            do { try p.run() } catch { cont.resume(returning: false) }
        }
    }

    /// Single-quotes a string for /bin/sh.
    private func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    enum CaptureError: LocalizedError {
        case cancelled
        var errorDescription: String? { "Packet capture was not started (administrator access was cancelled or failed)." }
    }
}
