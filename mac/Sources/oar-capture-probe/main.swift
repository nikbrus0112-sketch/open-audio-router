import CoreAudio
import Foundation

// Checks the "system audio recording" permission for whoever launched this probe
// (macOS attributes it to the responsible app, e.g. the terminal), then creates a
// real process tap for 0.5 s. Exit: 0 allowed, 2 denied, 3 prompt pending, 1 error.
//
// The permission state comes from TCC's TCCAccessPreflight/TCCAccessRequest, which
// have no public header; this diagnostic loads them at runtime and falls back to
// "unknown" if they're missing. The app itself never uses them.

let service = "kTCCServiceAudioCapture" as CFString
typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32 // C int
typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

func preflight() -> Int32? { // 0 authorized, 1 denied, other: not determined
    guard let sym = dlsym(tcc, "TCCAccessPreflight") else { return nil }
    return unsafeBitCast(sym, to: Preflight.self)(service, nil)
}

func makeTap() -> OSStatus {
    let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
    desc.isPrivate = true
    desc.name = "oar-capture-probe"
    var tap = AudioObjectID(kAudioObjectUnknown)
    let err = AudioHardwareCreateProcessTap(desc, &tap)
    if err == noErr {
        Thread.sleep(forTimeInterval: 0.5)
        AudioHardwareDestroyProcessTap(tap)
    }
    return err
}

var state = preflight()
if state != 0 && state != 1, let sym = dlsym(tcc, "TCCAccessRequest") {
    // Not decided yet: ask (shows the system prompt) and give it a moment.
    let done = DispatchSemaphore(value: 0)
    unsafeBitCast(sym, to: Request.self)(service, nil) { _ in done.signal() }
    _ = done.wait(timeout: .now() + 0.5)
    state = preflight()
}

// The permission decides the result; the tap only confirms an "allowed" state works.
switch state {
case 1: print("denied"); exit(2)
case nil: print("permission state unavailable on this macOS"); exit(1)
case 0: break
default: print("prompt pending"); exit(3)
}
let err = makeTap()
guard err == noErr else { print("allowed, but creating a tap failed (\(err))"); exit(1) }
print("allowed")
