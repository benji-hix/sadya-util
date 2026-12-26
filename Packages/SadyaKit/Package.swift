// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SadyaKit",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: ["SadyaCore", "CableCore", "CableTransport", "CableMac", "StayAwakeUI", "DeviceCheckUI"].map { .library(name: $0, targets: [$0]) }
        + [.executable(name: "sadya-probe", targets: ["sadya-probe"])],
    targets: [
        // The list of utilities. No dependency on any one utility.
        .target(name: "SadyaCore"),
        // Pure logic: cable facts, marker decoding, conclusions, wire format.
        .target(name: "CableCore"),
        // Speed test: phone-side responder, Mac-side client over USB.
        .target(name: "CableTransport", dependencies: ["CableCore"]),
        // Mac-only, read-only I/O Registry access.
        .target(name: "CableMac", dependencies: ["CableCore"]),
        .executableTarget(name: "sadya-probe", dependencies: ["CableCore", "CableMac", "CableTransport"]),
        // Keeping an iPhone's screen on: when to hold it on, when to let go.
        .target(name: "StayAwakeCore"),
        // The Stay Awake screen for each app.
        .target(name: "StayAwakeUI", dependencies: ["StayAwakeCore", "SadyaCore"]),
        // Screen, sound and sensor checks: limits, and what counts as working.
        .target(name: "DeviceCheckCore"),
        // The Device Check screen for each app.
        .target(name: "DeviceCheckUI", dependencies: ["DeviceCheckCore", "SadyaCore"]),
        .testTarget(name: "DeviceCheckCoreTests", dependencies: ["DeviceCheckCore"]),
        .testTarget(name: "SadyaCoreTests", dependencies: ["SadyaCore"]),
        .testTarget(name: "StayAwakeCoreTests", dependencies: ["StayAwakeCore"]),
        .testTarget(name: "CableCoreTests", dependencies: ["CableCore"]),
        .testTarget(name: "CableTransportTests", dependencies: ["CableTransport", "CableCore"]),
        .testTarget(name: "CableMacTests", dependencies: ["CableMac", "CableCore"]),
    ]
)
