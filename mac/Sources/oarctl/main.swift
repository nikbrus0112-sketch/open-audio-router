import Foundation
import OARBridge

// oarctl <command> [args... | json]: sends one command to the running app and prints the reply.
ignoreSIGPIPE()
let argv = Array(CommandLine.arguments.dropFirst())
guard let cmd = argv.first else {
    FileHandle.standardError.write(Data("usage: oarctl <command> [args...|json]\n".utf8)); exit(64)
}
var req: [String: Any] = ["cmd": cmd]
let rest = Array(argv.dropFirst())
if rest.count == 1, let d = rest[0].data(using: .utf8),
   let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
    req.merge(obj) { _, b in b }
    req["cmd"] = cmd
} else {
    req["args"] = rest
}
do {
    guard let reply = try LineClient.request(Paths.controlSocket, req, timeout: 10) as? [String: Any] else { exit(1) }
    if reply["ok"] as? Bool == true {
        let result = reply["result"] ?? NSNull()
        if let s = result as? String { print(s) }
        else if !(result is NSNull) {
            let d = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])
            print(String(decoding: d, as: UTF8.self))
        }
    } else {
        FileHandle.standardError.write(Data("error: \(reply["error"] ?? "unknown")\n".utf8)); exit(1)
    }
} catch let e as LineClient.NotRunning {
    FileHandle.standardError.write(Data("Open Audio Router is not running (\(e))\n".utf8)); exit(2)
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8)); exit(1)
}
