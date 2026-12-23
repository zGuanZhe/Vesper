import Darwin
import Foundation

/// Lightweight, zero-polling on-demand runtime telemetry for the Phase D health check card.
struct CompanionHealthSnapshot: Sendable {
    let residentMemoryMB: Double
    let isPersistentCertSigned: Bool
    let antigravityHookInstalled: Bool
    let agySoulAvailable: Bool

    static func capture(agySoulAvailable: Bool, antigravityHookInstalled: Bool) -> CompanionHealthSnapshot {
        CompanionHealthSnapshot(
            residentMemoryMB: currentResidentMemoryMB(),
            isPersistentCertSigned: checkPersistentLocalSigning(),
            antigravityHookInstalled: antigravityHookInstalled,
            agySoulAvailable: agySoulAvailable
        )
    }

    private static func currentResidentMemoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: 1) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return 0 }
        return Double(info.resident_size) / (1024.0 * 1024.0)
    }

    private static func checkPersistentLocalSigning() -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        proc.arguments = ["-dv", Bundle.main.bundlePath]
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = Pipe()
        do {
            try proc.run()
            let data = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            let text = String(data: data, encoding: .utf8) ?? ""
            return text.contains("Vesper Local Dev")
        } catch {
            return false
        }
    }
}
