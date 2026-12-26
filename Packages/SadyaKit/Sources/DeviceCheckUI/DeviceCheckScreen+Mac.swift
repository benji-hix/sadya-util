#if os(macOS)
import AppKit
import DeviceCheckCore
import SwiftUI

public struct DeviceCheckScreen: View {
    @State private var model = DeviceCheckModel(items: Self.items)

    private static var items: [CheckItem] {
        CheckItem.mac(displays: Display.all.map(\.surface), hasSpeaker: MacAudio.hasBuiltInSpeaker, hasMicrophone: MacAudio.hasBuiltInMicrophone)
    }

    public init() {}

    public var body: some View {
        CheckList(model: model, limits: "This looks at the Mac's displays, speakers and microphone. macOS gives apps no public way to read its other sensors. For battery health, open System Settings > Battery. To check an iPhone, open Device Check on the iPhone.")
            .sheet(item: Bindable(model).active) { item in
                MacCheck(item: item, finish: { model.finish(item, $0) })
                    .id(item)
                    .frame(width: 520, height: 460)
                    .overlay(alignment: .topTrailing) {
                        Button("Cancel", role: .cancel) { model.cancel() }.keyboardShortcut(.cancelAction).padding()
                    }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                model.setItems(Self.items, keepingFinished: true)
            }
    }
}

private struct MacCheck: View {
    let item: CheckItem
    let finish: Finish

    var body: some View {
        switch item {
        case .screen(let surface): MacColorCheck(title: item.title, surface: surface, finish: finish)
        case .microphones: MicrophoneCheck(finish: finish)
        default: SpeakerCheck(item: item, finish: finish)
        }
    }
}

struct Display {
    let screen: NSScreen
    let surface: Surface

    /// The number each external display got when it was first seen, so a
    /// result never moves to another display when one is unplugged.
    @MainActor private static var numbers: [String: Int] = [:]

    @MainActor static var all: [Display] {
        var seen: Set<String> = []
        return NSScreen.screens.map { screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            if let number, CGDisplayIsBuiltin(number) != 0 { return Display(screen: screen, surface: .builtIn) }
            var key = number.flatMap { CGDisplayCreateUUIDFromDisplayID($0)?.takeRetainedValue() }
                .map { CFUUIDCreateString(nil, $0) as String } ?? "display \(number ?? 0)"
            // Two displays that claim to be the same one.
            if !seen.insert(key).inserted { key += " \(number ?? 0)" }
            let assigned = numbers[key] ?? numbers.count + 1
            numbers[key] = assigned
            return Display(screen: screen, surface: .external(assigned))
        }
    }
}

private struct MacColorCheck: View {
    let title: String
    let surface: Surface
    let finish: Finish
    @State private var cover = ColorCover()
    @State private var isMissing = false

    var body: some View {
        CheckPage(title: title, text: "Clean the display first. It fills with six plain colors, one at a time. Click or press Space for the next one, or Esc to stop. Look for dots that stay dark or stay lit, lines, and uneven patches. Brightness isn't changed.") {
            if isMissing { ProblemText(message: "This display isn't connected.") }
            if cover.ended == .timedOut { ProblemText(message: "Stopped after a minute on one color, to protect the display.") }
        } actions: {
            if cover.ended == .finished {
                WideButton(title: "Looks fine", prominent: true) { finish(.init(.passed, .judged)) }
                WideButton(title: "I saw a problem") { finish(.init(.problem, .judged, "Dots, lines or uneven patches.")) }
                WideButton(title: "Show the colors again") { show() }
            } else {
                WideButton(title: "Show the colors", prominent: true) { show() }
            }
        }
        .onDisappear { cover.close(.stopped) }
    }

    private func show() {
        let display = Display.all.first { $0.surface == surface }
        isMissing = display == nil
        if let display { cover.show(on: display.screen) }
    }
}

/// A borderless window over one display.
@MainActor @Observable
final class ColorCover {
    enum End { case finished, stopped, timedOut }
    private(set) var ended: End?
    fileprivate var color = TestColor.black
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var timeout: Task<Void, Never>?

    func show(on screen: NSScreen) {
        close(.stopped)
        ended = nil
        color = .black
        let window = CoverWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .screenSaver
        window.advance = { [weak self] in self?.advance() }
        window.cancel = { [weak self] in self?.close(.stopped) }
        window.contentView = NSHostingView(rootView: CoverView(cover: self))
        window.setFrame(screen.frame, display: true)
        window.makeKeyAndOrderFront(nil)
        self.window = window
        restartTimeout()
    }

    func advance() {
        guard let next = color.next else { close(.finished); return }
        color = next
        restartTimeout()
    }

    func close(_ end: End) {
        timeout?.cancel()
        guard let window else { return }
        self.window = nil
        window.orderOut(nil)
        ended = end
    }

    private func restartTimeout() {
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: TestColor.longest)
            if !Task.isCancelled { self?.close(.timedOut) }
        }
    }
}

private struct CoverView: View {
    let cover: ColorCover
    var body: some View { cover.color.color.ignoresSafeArea().accessibilityLabel(cover.color.name) }
}

private final class CoverWindow: NSWindow {
    var advance: () -> Void = {}
    var cancel: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func mouseDown(with event: NSEvent) { advance() }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: cancel()
        case 49, 36, 124: if !event.isARepeat { advance() }
        default: break
        }
    }
    // Another window came forward, so don't stay on top of it.
    override func resignKey() { super.resignKey(); cancel() }
}
#endif
