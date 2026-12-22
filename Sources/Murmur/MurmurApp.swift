import AppKit
import SwiftUI

@main
struct MurmurApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            ContentView()
                .environmentObject(model)
        } label: {
            Image(systemName: model.isPlaying ? "waveform.circle.fill" : "waveform.circle")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var debugWindow: NSWindow?
    private var hotKey: HotKey?

    /// Developer aid: `MURMUR_WINDOW=1` shows the popover UI in a normal window for screenshots.
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Control-Option-Space toggles playback from anywhere.
        hotKey = HotKey(keyCode: 49, modifiers: 0x1000 | 0x0800) {   // controlKey | optionKey
            MainActor.assumeIsolated { AppModel.shared.togglePlayback() }
        }
        guard ProcessInfo.processInfo.environment["MURMUR_WINDOW"] != nil else { return }
        MainActor.assumeIsolated {
            let host = NSHostingController(rootView: ContentView().environmentObject(AppModel.shared))
            let window = NSWindow(contentViewController: host)
            window.title = "Murmur"
            window.styleMask = [.titled, .closable]
            window.makeKeyAndOrderFront(nil)
            debugWindow = window
        }
    }
}
