import CoreGraphics
import Foundation
import IOKit
import IOKit.ps

/// Seconds since the last keyboard / mouse / trackpad event, system-wide (works at the lock screen).
func hidIdleSeconds() -> Double? {
    let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
    guard svc != 0 else { return nil }
    defer { IOObjectRelease(svc) }
    guard let prop = IORegistryEntryCreateCFProperty(svc, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() else { return nil }
    if let n = prop as? NSNumber { return n.doubleValue / 1_000_000_000 }
    if let d = prop as? Data, d.count >= 8 {
        return Double(d.withUnsafeBytes { $0.load(as: UInt64.self) }) / 1_000_000_000
    }
    return nil
}

func screenIsLockedNow() -> Bool {
    guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
    return (dict["CGSSessionScreenIsLocked"] as? Bool) ?? ((dict["CGSSessionScreenIsLocked"] as? Int) == 1)
}

func onACPower() -> Bool {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
    else { return true }
    return type == kIOPSACPowerValue
}

/// The account's failed-login counter from Open Directory (readable without root; resets on success).
func failedLoginCount() -> Int? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/dscl")
    p.arguments = [".", "-read", "/Users/\(NSUserName())", "accountPolicyData"]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard let text = String(data: data, encoding: .utf8),
          let start = text.range(of: "<?xml"),
          let plist = try? PropertyListSerialization.propertyList(
              from: Data(text[start.lowerBound...].utf8), format: nil) as? [String: Any]
    else { return nil }
    return (plist["failedLoginCount"] as? NSNumber)?.intValue ?? 0
}
