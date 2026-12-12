import AppKit
import OARAudio
import OARBridge
import OARUI
import SwiftUI

let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

final class AppDelegate: NSObject, NSApplicationDelegate {
    let control = ControlServer()
    var devices: DeviceMonitor!

    func applicationWillFinishLaunching(_ note: Notification) {
        // Single instance: a second launch quits before touching the socket.
        let me = ProcessInfo.processInfo.processIdentifier
        let id = Bundle.main.bundleIdentifier ?? ""
        if NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != me }) {
            exit(0)
        }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        devices = DeviceMonitor()
        control.handler = { [unowned self] req in try self.command(req) }
        do { try control.start() } catch { NSLog("control socket: \(error)") }
    }

    func applicationWillTerminate(_ note: Notification) { control.stop() }

    func command(_ req: ControlRequest) throws -> Any? {
        switch req.cmd {
        case "ping": return "pong \(appVersion)"
        case "quit":
            DispatchQueue.main.async { NSApp.terminate(nil) } // reply first
            return "bye"
        case "devices": return try jsonObject(devices.devices)
        case "state": return ["version": appVersion, "pid": Int(ProcessInfo.processInfo.processIdentifier)]
        default: throw ControlError("unknown command: \(req.cmd)")
        }
    }
}

@main
struct OpenAudioRouterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra("Open Audio Router", systemImage: "speaker.wave.2") {
            PlaceholderPanel()
        }
        .menuBarExtraStyle(.window)
    }
}

/// Encodes a Codable value into JSONSerialization-friendly objects for control replies.
func jsonObject<T: Encodable>(_ value: T) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
}
