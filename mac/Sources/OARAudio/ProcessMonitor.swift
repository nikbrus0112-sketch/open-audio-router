import AppKit
import CoreAudio
import Darwin
import Foundation
import OARCore

/// Lists Core Audio process objects grouped by app, and calls `onChange` (main queue)
/// when processes come and go or start/stop producing output.
public final class ProcessMonitor {
    public private(set) var apps: [AudioApp] = []
    public private(set) var processes: [AudioProcessInfo] = []
    public var onChange: (() -> Void)?
    var listToken: (() -> Void)?
    var runningTokens: [AudioObjectID: () -> Void] = [:]
    var workspaceObserver: NSObjectProtocol?
    let selfPID = ProcessInfo.processInfo.processIdentifier

    let listening: Bool

    public init(listen: Bool = true) {
        listening = listen
        defer { refresh(notify: false) } // after the listeners exist, so running apps get per-process listeners too
        guard listen else { return }
        listToken = CA.listen(CA.system, kAudioHardwarePropertyProcessObjectList) { [weak self] in self?.refresh() }
        // A helper started before its app finished launching may regroup once the app appears.
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
    }

    deinit {
        listToken?()
        runningTokens.values.forEach { $0() }
        if let o = workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
    }

    public func app(_ bundleID: String) -> AudioApp? { apps.first { $0.bundleID == bundleID } }

    public func refresh(notify: Bool = true) {
        let ids = CA.array(CA.system, kAudioHardwarePropertyProcessObjectList, of: AudioObjectID.self)
        // Per-process "is producing output" listeners: add for new objects, drop for gone ones.
        if listening {
            for id in ids where runningTokens[id] == nil {
                runningTokens[id] = CA.listen(id, kAudioProcessPropertyIsRunningOutput) { [weak self] in self?.refresh() }
            }
            for (id, remove) in runningTokens where !ids.contains(id) { remove(); runningTokens[id] = nil }
        }
        let running = Self.runningApps()
        let procs: [AudioProcessInfo] = ids.compactMap { id in
            let pid: pid_t = CA.get(id, kAudioProcessPropertyPID, default: -1)
            guard pid > 0, pid != selfPID else { return nil }
            let bundle = CA.string(id, kAudioProcessPropertyBundleID) ?? ""
            let playing: UInt32 = CA.get(id, kAudioProcessPropertyIsRunningOutput, default: 0)
            let ppid = Self.parentPID(pid)
            let parentBundle = ppid > 1 ? (NSRunningApplication(processIdentifier: ppid)?.bundleIdentifier ?? "") : ""
            return AudioProcessInfo(objectID: id, pid: pid, bundleID: bundle, executable: Self.executableName(pid),
                                    parentBundleID: parentBundle, playing: playing != 0)
        }
        let next = AppGrouping.group(procs, runningApps: running)
        processes = procs
        guard next != apps else { return }
        apps = next
        if notify { onChange?() }
    }

    static func runningApps() -> [String: String] {
        var out: [String: String] = [:]
        for a in NSWorkspace.shared.runningApplications {
            guard let id = a.bundleIdentifier else { continue }
            out[id] = a.localizedName ?? id
        }
        return out
    }

    static func executableName(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return "pid \(pid)" }
        return URL(fileURLWithPath: String(cString: buf)).lastPathComponent
    }

    static func parentPID(_ pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }
}
