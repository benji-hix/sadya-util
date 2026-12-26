import Foundation

/// One of the screens a device can have.
public enum Surface: Hashable, Sendable {
    case only
    case inner, outer
    case builtIn
    case external(Int)

    var name: String {
        switch self {
        case .only: ""
        case .inner: "inner "
        case .outer: "outer "
        case .builtIn: "built-in "
        case .external(let number): "external \(number) "
        }
    }
}

public enum CheckItem: Hashable, Sendable, Identifiable {
    case screen(Surface), touch(Surface)
    case loudspeaker, earpiece, leftSpeaker, rightSpeaker
    case microphones
    case motion, barometer, proximity, hinge

    public var id: Self { self }

    public enum Group: String, CaseIterable, Sendable {
        case screen = "Screen", sound = "Sound", sensors = "Sensors"
    }

    public var group: Group {
        switch self {
        case .screen, .touch: .screen
        case .loudspeaker, .earpiece, .leftSpeaker, .rightSpeaker, .microphones: .sound
        case .motion, .barometer, .proximity, .hinge: .sensors
        }
    }

    public var title: String {
        switch self {
        case .screen(let surface): "\(surface.name)screen colors".sentenceCased
        case .touch(let surface): "\(surface.name)touch".sentenceCased
        case .loudspeaker: "Loudspeaker"
        case .earpiece: "Earpiece"
        case .leftSpeaker: "Left speaker"
        case .rightSpeaker: "Right speaker"
        case .microphones: "Microphones"
        case .motion: "Movement sensors"
        case .barometer: "Air pressure sensor"
        case .proximity: "Proximity sensor"
        case .hinge: "Hinge"
        }
    }

    /// The screen this check has to run on, if it matters.
    public var surface: Surface? {
        switch self {
        case .screen(let surface), .touch(let surface): surface
        default: nil
        }
    }

    public static func iPhone(hasHinge: Bool) -> [CheckItem] {
        let screens: [Surface] = hasHinge ? [.inner, .outer] : [.only]
        return screens.flatMap { [.screen($0), .touch($0)] }
            + [.loudspeaker, .earpiece, .microphones, .motion, .barometer, .proximity]
            + (hasHinge ? [.hinge] : [])
    }

    /// Macs without a microphone, such as Mac mini, have a single speaker.
    public static func mac(displays: [Surface], hasSpeaker: Bool, hasMicrophone: Bool) -> [CheckItem] {
        displays.map { .screen($0) }
            + (hasSpeaker ? (hasMicrophone ? [.leftSpeaker, .rightSpeaker] : [.loudspeaker]) : [])
            + (hasMicrophone ? [.microphones] : [])
    }
}

private extension String {
    var sentenceCased: String { prefix(1).uppercased() + dropFirst() }
}

public struct CheckResult: Hashable, Sendable {
    public enum Outcome: Sendable { case passed, problem, couldNotTest }
    /// Who decided: the app from readings, or the person looking and listening.
    public enum Basis: Sendable { case measured, judged }

    public var outcome: Outcome
    public var basis: Basis
    public var note: String

    public init(_ outcome: Outcome, _ basis: Basis, _ note: String = "") {
        self.outcome = outcome; self.basis = basis; self.note = note
    }

    public var label: String {
        switch (outcome, basis) {
        case (.passed, .measured): "Passed, measured"
        case (.passed, .judged): "Passed, your call"
        case (.problem, .measured): "Problem, measured"
        case (.problem, .judged): "Problem, your call"
        case (.couldNotTest, _): "Couldn't test"
        }
    }
}

/// The list of checks for one device, and what each one found.
public struct CheckSheet: Sendable {
    public private(set) var items: [CheckItem]
    public private(set) var results: [CheckItem: CheckResult] = [:]

    public init(items: [CheckItem]) { self.items = items }

    /// Keeps results for checks that are still on the list. With
    /// `keepingFinished`, checks that have a result stay on it too, so
    /// unplugging a display doesn't lose what was found. So does `active`, the
    /// one being checked now.
    public mutating func setItems(_ new: [CheckItem], keepingFinished: Bool = false, active: CheckItem? = nil) {
        let kept = keepingFinished ? items.filter { (results[$0] != nil || $0 == active) && !new.contains($0) } : []
        items = CheckItem.Group.allCases.flatMap { group in (new + kept).filter { $0.group == group } }
        results = results.filter { items.contains($0.key) }
    }

    public mutating func record(_ result: CheckResult, for item: CheckItem) {
        guard items.contains(item) else { return }
        results[item] = result
    }

    public mutating func clear() { results = [:] }

    /// The first check after `item` that has no result, or the first of all.
    public func next(after item: CheckItem? = nil) -> CheckItem? {
        let start = item.flatMap(items.firstIndex).map { $0 + 1 } ?? 0
        return items[start...].first { results[$0] == nil }
    }

    public var summary: String {
        guard !results.isEmpty else { return "Nothing checked yet." }
        let count = { (outcome: CheckResult.Outcome) in results.values.count { $0.outcome == outcome } }
        var parts = ["\(count(.passed)) passed"]
        if count(.problem) > 0 { parts.append("\(count(.problem)) with a problem") }
        if count(.couldNotTest) > 0 { parts.append("\(count(.couldNotTest)) couldn't be tested") }
        let left = items.count - results.count
        if left > 0 { parts.append("\(left) not checked") }
        return parts.joined(separator: ", ") + "."
    }

    public static let notCovered = "Not covered: battery health, repair history, cameras, buttons, Face ID, wireless and charging."

    /// Plain text to share. Holds a model and system version, never a device
    /// name or serial number.
    public func report(device: String, system: String, date: String) -> String {
        let lines = items.map { item in
            guard let result = results[item] else { return "- \(item.title): not checked" }
            return "- \(item.title): \(result.label)" + (result.note.isEmpty ? "" : ". \(result.note)")
        }
        return (["Device check, \(date)", "\(device), \(system)", summary, ""] + lines + ["", Self.notCovered])
            .joined(separator: "\n")
    }
}
