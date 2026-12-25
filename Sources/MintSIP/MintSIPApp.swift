import AVFoundation
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.regular)
        // Prompt for the microphone up front so the first call doesn't stall on it.
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        MainActor.assumeIsolated {
            AppModel.shared.start()
            if !AppModel.shared.settings.account.isConfigured { AppModel.shared.showSetup = true }
            applyWindowLevel(AppModel.shared.settings.alwaysOnTop)
            applyAppearance(AppModel.shared.settings.appearance)
        }
    }

    func applicationWillTerminate(_ n: Notification) {
        MainActor.assumeIsolated {
            AppModel.shared.capture.stop(reveal: false)
            AppModel.shared.stop()
        }
    }

    /// sip:, tel: and callto: links only fill in the number: a web page or another app mustn't be able to place a call.
    func application(_ app: NSApplication, open urls: [URL]) {
        guard let url = urls.last else { return }
        MainActor.assumeIsolated {
            AppModel.shared.dialText = SIPURI.fromLink(url)
            app.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.makeKeyAndOrderFront(nil)
            app.activate(ignoringOtherApps: true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
}

@main
struct MintSIPApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        Window(AppInfo.name, id: "main") {
            MainView().environmentObject(model).environmentObject(model.capture)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 920, height: 700)
        .commands {
            CommandGroup(after: .appSettings) {
                Button("Set Up Account…") { model.showSetup = true }
                AccountMenuItem()
            }
            CommandMenu("Call") {
                Button("Hang Up All") { model.hangupAll() }.keyboardShortcut(".", modifiers: .command)
                Button("Redial") {
                    if let r = model.history.first(where: { $0.direction == .outgoing }) { model.dial(r.number) }
                }.keyboardShortcut("r", modifiers: [.command, .shift])
                Divider()
                CaptureMenuItem(capture: model.capture)
            }
        }

        Window("Account", id: "account") {
            AccountView().environmentObject(model)
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView().environmentObject(model).environmentObject(model.capture)
        }

        MenuBarExtra {
            Button(model.regStatus) {}.disabled(true)
            Button(model.online ? "Set Away" : "Set Online") { model.setOnline(!model.online) }
            Toggle("Do Not Disturb", isOn: $model.settings.dnd)
            Divider()
            Button("Show \(AppInfo.name)") { NSApp.activate(ignoringOtherApps: true); NSApp.windows.first?.makeKeyAndOrderFront(nil) }
            Button("Quit") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: model.calls.isEmpty ? "phone" : "phone.fill")
        }
    }
}

struct AccountMenuItem: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("All Account Settings…") { openWindow(id: "account") }.keyboardShortcut("a", modifiers: [.command, .option])
    }
}

struct CaptureMenuItem: View {
    @ObservedObject var capture: PacketCapture
    var body: some View {
        Button(capture.running ? "Stop Packet Capture" : "Start Packet Capture…") { AppModel.shared.toggleCapture() }
            .keyboardShortcut("p", modifiers: [.command, .shift])
    }
}
