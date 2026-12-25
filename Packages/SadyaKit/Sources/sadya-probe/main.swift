#if os(macOS)
import CableCore
import CableMac
import CableTransport
import Foundation

// Usage: sadya-probe [--dump] [--test] [--phone-model iPhone19,4]
// --test times a transfer. It needs Sadya Util open on the one iPhone attached by USB.
let arguments = CommandLine.arguments

if arguments.contains("--dump") {
    print(String(decoding: try PortReader.dump(), as: UTF8.self))
} else if arguments.contains("--test") {
    let phones = try await USBPhoneLink.phones()
    guard phones.count == 1 else { print("Attach one iPhone by USB. Found \(phones.count)."); exit(1) }
    let hello = try await USBPhoneLink.hello(phones[0])
    let speed = try await USBPhoneLink.measure(phones[0])
    print("\(hello.model): to iPhone \(Rate.text(speed.toPhoneBitsPerSecond)), from iPhone \(Rate.text(speed.fromPhoneBitsPerSecond))")
} else {
    let model = arguments.firstIndex(of: "--phone-model").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
    for port in PortReader.snapshots(phoneModel: model) { describe(port) }
}

func describe(_ port: PortSnapshot) {
    print("Port \(port.portNumber): \(port.connected ? "connected" : "nothing detected")")
    guard port.connected else { return }
    print("  Active: \(port.active.map(\.rawValue).sorted().joined(separator: ", "))")
    if let generation = port.usb3Generation { print("  USB 3 generation: \(generation)") }
    if let gbps = port.thunderboltGbps { print("  Thunderbolt/USB4: \(gbps) Gb/s") }
    if let c = port.charger { print("  Charger: \(c.name ?? "unnamed"), \(c.volts.formatted()) V, \(c.amps.formatted()) A") }
    if let d = port.device {
        print("  Device: \(d.name), link \(d.linkBitsPerSecond.map(Rate.text) ?? "unknown"), device limit \(d.deviceLimitBitsPerSecond.map(Rate.text) ?? "unknown")")
    }
    let assessment = CableAssessment(port: port)
    print("  Result: \(assessment.headline) [\(assessment.evidence.label)]")
    for f in assessment.findings { print("  - \(f.title): \(f.value) [\(f.evidence.label)] \(f.detail)") }
    if let advice = assessment.advice { print("  Next: \(advice)") }
}
#else
print("sadya-probe runs on a Mac only.")
#endif
