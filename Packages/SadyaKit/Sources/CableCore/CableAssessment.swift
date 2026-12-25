import Foundation

/// Turns raw facts into plain conclusions, each tagged with how we know it.
public struct CableAssessment: Codable, Hashable, Sendable {
    public var headline: String
    /// How we know the headline.
    public var evidence: Evidence
    public var findings: [Finding]
    /// The next thing to try for a better answer, if any.
    public var advice: String?

    public init(port: PortSnapshot, measurement: SpeedMeasurement? = nil) {
        guard port.connected else {
            self.init(headline: "Nothing detected", evidence: .unknown, findings: [],
                      advice: "Plug the cable into the Mac and connect its other end to your iPhone. A cable with a loose end can't be detected.")
            return
        }
        let marker: CableMarker? = if case .read(let m) = port.marker { m } else { nil }
        let speed = Self.dataSpeed(port, marker, measurement)
        var findings = [speed.finding]
        if let measurement {
            findings.append(Finding(.measuredSpeed, Rate.text(measurement.best), .measured,
                "To iPhone \(Rate.text(measurement.toPhoneBitsPerSecond)), from iPhone \(Rate.text(measurement.fromPhoneBitsPerSecond)). The cable can do at least this; the phone, Mac and software also slow a test down."))
        }
        findings += [Self.video(port, marker, speed.provenBps), Self.thunderbolt(port, marker), Self.power(port, marker), Self.chip(port, marker)]
        if let marker {
            findings.append(Finding(.construction, marker.construction == .active ? "Active" : "Passive", .read,
                marker.construction == .active ? "Has signal-boosting electronics inside." : "Plain wires, no signal boosting."))
        }
        self.init(headline: speed.headline, evidence: speed.finding.evidence, findings: findings, advice: Self.advice(port, marker, speed))
    }

    init(headline: String, evidence: Evidence, findings: [Finding], advice: String?) {
        self.headline = headline; self.evidence = evidence; self.findings = findings; self.advice = advice
    }

    struct Speed { var headline: String; var finding: Finding; var provenBps: Double? }

    /// Fastest link that is running through the cable now.
    static func runningBps(_ p: PortSnapshot) -> Double? {
        var rates: [Double] = []
        if p.active.contains(.cio), let g = p.thunderboltGbps { rates.append(Double(g) * 1e9) }
        if p.active.contains(.usb3) {
            switch p.usb3Generation { case 1: rates.append(5e9); case 2: rates.append(10e9); default: break }
        }
        if let d = p.device?.linkBitsPerSecond { rates.append(d) }
        if rates.isEmpty, p.active.contains(.usb2) { rates.append(480e6) }
        return rates.max()
    }

    private static func dataSpeed(_ p: PortSnapshot, _ m: CableMarker?, _ t: SpeedMeasurement?) -> Speed {
        // A measured rate above the reported link would mean the report is off; trust the larger proof.
        let running = [runningBps(p), t?.best].compactMap { $0 }.max()
        if let rated = m?.speed {
            var detail = "This is the rating stored in the cable's own chip."
            if let running, !p.active.contains(.cio) { detail += " In this test the link ran at \(Rate.text(running)), which the connected device can also limit." }
            return Speed(headline: rated.label, finding: Finding(.dataSpeed, rated.label, .read, detail), provenBps: running)
        }
        guard let running else {
            return Speed(headline: "Speed unknown", finding: Finding(.dataSpeed, "Unknown", .unknown,
                "No data link is running. A charger can't show a cable's data speed."), provenBps: nil)
        }
        if running > 480e6 {
            let v = "At least \(Rate.text(running))"
            return Speed(headline: v, finding: Finding(.dataSpeed, v, runningBps(p) == running ? .read : .measured,
                p.active.contains(.cio)
                    ? "The Mac's Thunderbolt controller reports this for the cable. The link itself may be running slower."
                    : "The link through this cable is running at this speed. The cable may be faster than the connected device can show."), provenBps: running)
        }
        if let limit = p.device?.deviceLimitBitsPerSecond, limit > 480e6 {
            return Speed(headline: "Probably USB 2.0, 480 Mb/s", finding: Finding(.dataSpeed, "Probably 480 Mb/s", .inferred,
                "\(p.device!.name) can go faster, but the link settled at USB 2.0 speed. That usually means the cable lacks the fast wires. A loose plug can look the same."), provenBps: running)
        }
        if running < 480e6 {
            let v = "At least \(Rate.text(running))"
            return Speed(headline: v, finding: Finding(.dataSpeed, v, .read,
                "The connected device is slow, so it can't show what the cable can do. Try your iPhone instead."), provenBps: running)
        }
        return Speed(headline: "At least 480 Mb/s", finding: Finding(.dataSpeed, "At least 480 Mb/s", .read,
            "The link is running at USB 2.0 speed, but the connected device may be the limit."), provenBps: running)
    }

    private static func video(_ p: PortSnapshot, _ m: CableMarker?, _ proven: Double?) -> Finding {
        if p.active.contains(.displayPort) { return Finding(.video, "Yes", .read, "A display signal is running through it now.") }
        if (proven ?? 0) > 480e6 || (m?.speed).map({ $0 > .usb2 }) == true {
            return Finding(.video, "Probably", .inferred, "It has fast data wires, which displays also use. Not tested with a display.")
        }
        if m?.speed == .usb2 { return Finding(.video, "No", .inferred, "The cable's chip says USB 2.0 only, so it lacks the wires a display needs.") }
        if p.active.contains(.usb2), (p.device?.deviceLimitBitsPerSecond ?? 0) > 480e6 {
            return Finding(.video, "Probably not", .inferred, "The fast wires a display needs don't seem to be there.")
        }
        return Finding(.video, "Unknown", .unknown, "Nothing connected so far shows this.")
    }

    private static func thunderbolt(_ p: PortSnapshot, _ m: CableMarker?) -> Finding {
        if p.active.contains(.cio) { return Finding(.thunderbolt, "Yes", .read, "A Thunderbolt or USB4 link is running through it now.") }
        if let s = m?.speed {
            if s >= .gen3 { return Finding(.thunderbolt, "Yes, rated for USB4", .inferred, "Based on the speed in the cable's chip. Not tested with a Thunderbolt device.") }
            if s == .usb2 { return Finding(.thunderbolt, "No", .inferred, "The cable's chip says USB 2.0 only.") }
        }
        return Finding(.thunderbolt, "Unknown", .unknown, "An iPhone can't test this. It needs a Thunderbolt device or a readable cable chip.")
    }

    private static func power(_ p: PortSnapshot, _ m: CableMarker?) -> Finding {
        if let w = m?.maxWatts { return Finding(.power, "Up to \(w) W", .read, "Rating stored in the cable's chip.") }
        if let c = p.charger {
            let now = "The charger agreed to \(Int((c.volts * c.amps).rounded())) W (\(c.volts.formatted()) V, \(c.amps.formatted()) A)."
            if c.amps > 3.05 {
                return Finding(.power, "At least 100 W", .inferred, now + " Chargers only offer more than 3 A when the cable identifies itself as a 5 A cable.")
            }
            return Finding(.power, "At least \(Int((c.volts * c.amps).rounded())) W", .read, now + " The charger may be the limit.")
        }
        return Finding(.power, "Unknown", .unknown, "USB-C cables should carry at least 60 W, but nothing here confirms it.")
    }

    private static func chip(_ p: PortSnapshot, _ m: CableMarker?) -> Finding {
        switch p.marker {
        case .read: Finding(.marker, "Found and read", .read, "Maker ID \(String(format: "0x%04X", m?.vendorID ?? 0)).")
        case .presentButUnread: Finding(.marker, "Details not available", .unknown, "The Mac lists a cable chip but doesn't share what it says.")
        case .notReported: Finding(.marker, "None reported", .unknown, "Normal for basic cables. The Mac also doesn't always ask.")
        }
    }

    private static func advice(_ p: PortSnapshot, _ m: CableMarker?, _ s: Speed) -> String? {
        if m?.speed != nil { return nil }
        if s.finding.evidence == .unknown { return "Connect the other end to your iPhone to test data speed." }
        if s.finding.evidence == .inferred { return "Unplug one end, turn that plug over (180 degrees), and push it firmly back into the same device. If the result stays the same, the cable is the likely reason." }
        return nil
    }
}

/// A tested cable the user has named and kept.
public struct CableRecord: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var testedAt: Date
    public var assessment: CableAssessment
    public init(id: UUID = UUID(), name: String, testedAt: Date = .now, assessment: CableAssessment) {
        self.id = id; self.name = name; self.testedAt = testedAt; self.assessment = assessment
    }
}
