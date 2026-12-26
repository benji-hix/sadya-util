#if os(iOS)
import CoreMotion
import DeviceCheckCore
import SwiftUI
import UIKit

/// What the phone's body is doing: how it is folded, and whether the app
/// fills the screen.
struct PhoneShape: Equatable {
    var hasHinge = false
    var isClosed = false
    var isFullyOpen = false
    var degrees: Int?
    var fillsScreen = true
    /// The screen the app is showing on, or nil when it isn't certain.
    var surface: Surface? = .only
}

struct PhoneShapeReader: UIViewRepresentable {
    @Binding var shape: PhoneShape

    func makeUIView(context: Context) -> Reader { Reader() }
    func updateUIView(_ view: Reader, context: Context) { view.changed = { shape = $0 } }

    final class Reader: UIView {
        var changed: (PhoneShape) -> Void = { _ in }
        private var shape = PhoneShape()
        /// The inner screen's size, once seen with the phone fully open. A
        /// phone opened a little may still be showing on its outer screen.
        private static var innerSize: CGSize?

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            if #available(iOS 27.1, *) {
                addInteraction(UIHingeInteraction { [weak self] _, update in
                    // Nil while moving between screens, so keep the last answer.
                    guard let self, let hinge = update.hinge else { return }
                    var new = shape
                    new.hasHinge = hinge.status != .unknown || new.hasHinge
                    new.isClosed = hinge.status == .closed
                    new.isFullyOpen = hinge.status == .fullyOpen
                    new.degrees = Int((hinge.angle * 180 / .pi).rounded())
                    set(new)
                })
            }
        }
        required init?(coder: NSCoder) { fatalError("Not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let window, let screen = window.windowScene?.screen else { return }
            var new = shape
            new.fillsScreen = abs(window.bounds.width * window.bounds.height - screen.bounds.width * screen.bounds.height) < 1
            set(new)
        }

        private func set(_ reading: PhoneShape) {
            var new = reading
            if new.hasHinge {
                let size = window?.windowScene?.screen.nativeBounds.size
                if new.isFullyOpen, let size { Self.innerSize = size }
                new.surface = new.isClosed ? .outer : new.isFullyOpen || (size != nil && size == Self.innerSize) ? .inner : nil
            }
            guard new != shape else { return }
            shape = new
            // Not during a layout pass or a SwiftUI update.
            DispatchQueue.main.async { [self] in changed(shape) }
        }
    }
}

/// Draws the squares and reports real touch points, including those between
/// frames. Both use the screen's own fixed directions, so turning the phone
/// doesn't lose progress.
struct TouchReader: UIViewRepresentable {
    let grid: TouchGrid?
    let sized: (CGSize) -> Void
    let touched: ([CGPoint]) -> Void
    let lifted: () -> Void

    func makeUIView(context: Context) -> Pad {
        let pad = Pad()
        pad.isMultipleTouchEnabled = true
        pad.contentMode = .redraw
        pad.backgroundColor = .systemBackground
        pad.isAccessibilityElement = true
        pad.accessibilityLabel = "Touch area"
        pad.accessibilityTraits = .allowsDirectInteraction
        return pad
    }
    func updateUIView(_ pad: Pad, context: Context) {
        pad.touched = touched
        pad.lifted = lifted
        pad.sized = sized
        if pad.grid != grid { pad.grid = grid; pad.setNeedsDisplay() }
    }

    final class Pad: UIView {
        var touched: ([CGPoint]) -> Void = { _ in }
        var lifted: () -> Void = {}
        var sized: (CGSize) -> Void = { _ in }
        var grid: TouchGrid?
        private var screen: UIScreen? { window?.windowScene?.screen }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let size = screen?.fixedCoordinateSpace.bounds.size else { return }
            DispatchQueue.main.async { [self] in sized(size) }
        }

        override func draw(_ rect: CGRect) {
            guard let grid, let screen else { return }
            for index in 0..<grid.count {
                (grid.touched.contains(index) ? UIColor.systemGreen : .systemGray4).setFill()
                UIRectFill(convert(grid.rect(index), from: screen.fixedCoordinateSpace).insetBy(dx: 1, dy: 1))
            }
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { report(touches, event) }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { report(touches, event) }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { report(touches, event); liftIfDone(event) }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { liftIfDone(event) }

        private func report(_ touches: Set<UITouch>, _ event: UIEvent?) {
            guard let screen else { return }
            touched(touches.flatMap { event?.coalescedTouches(for: $0) ?? [$0] }
                .map { convert($0.preciseLocation(in: self), to: screen.fixedCoordinateSpace) })
        }
        private func liftIfDone(_ event: UIEvent?) {
            let down = event?.allTouches?.contains { $0.phase != .ended && $0.phase != .cancelled } ?? false
            if !down { lifted() }
        }
    }
}

/// Polls the movement sensors while a check is showing.
@MainActor
final class MotionReader {
    private let manager = CMMotionManager()

    func start() {
        manager.accelerometerUpdateInterval = 0.05
        manager.gyroUpdateInterval = 0.05
        manager.magnetometerUpdateInterval = 0.05
        manager.startAccelerometerUpdates()
        manager.startGyroUpdates()
        manager.startMagnetometerUpdates()
    }
    func stop() {
        manager.stopAccelerometerUpdates()
        manager.stopGyroUpdates()
        manager.stopMagnetometerUpdates()
    }
    func feed(_ judge: inout AxisJudge) {
        switch judge.sensor {
        case .accelerometer: if let now = manager.accelerometerData?.acceleration { judge.add(now.x, now.y, now.z) }
        case .gyroscope: if let now = manager.gyroData?.rotationRate { judge.add(now.x, now.y, now.z) }
        case .compass: if let now = manager.magnetometerData?.magneticField { judge.add(now.x, now.y, now.z) }
        }
    }
}

@MainActor
final class PressureReader {
    private let altimeter = CMAltimeter()

    static var isAvailable: Bool { CMAltimeter.isRelativeAltitudeAvailable() }
    static var isDenied: Bool { [.denied, .restricted].contains(CMAltimeter.authorizationStatus()) }

    /// Kilopascals. Ends if iOS reports an error, such as no permission.
    func readings() -> AsyncStream<Double> {
        let (stream, continuation) = AsyncStream.makeStream(of: Double.self)
        altimeter.startRelativeAltitudeUpdates(to: OperationQueue(), withHandler: Self.handler(continuation))
        return stream
    }
    func stop() { altimeter.stopRelativeAltitudeUpdates() }

    /// Outside the main actor, because readings arrive on their own queue.
    private nonisolated static func handler(_ continuation: AsyncStream<Double>.Continuation) -> CMAltitudeHandler {
        { data, error in
            if let data { continuation.yield(data.pressure.doubleValue) }
            if error != nil { continuation.finish() }
        }
    }
}
#endif
