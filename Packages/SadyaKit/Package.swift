// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SadyaKit",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: ["SadyaCore", "CableCore", "CableTransport", "CableMac", "StayAwakeUI", "TagCore"].map { .library(name: $0, targets: [$0]) }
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
        // What goes on an NFC tag, and when it is safe to write. No radio code.
        .target(name: "TagCore", dependencies: ["CableCore"]),
        .testTarget(name: "TagCoreTests", dependencies: ["TagCore", "CableCore"]),
        .testTarget(name: "SadyaCoreTests", dependencies: ["SadyaCore"]),
        .testTarget(name: "StayAwakeCoreTests", dependencies: ["StayAwakeCore"]),
        .testTarget(name: "CableCoreTests", dependencies: ["CableCore"]),
        .testTarget(name: "CableTransportTests", dependencies: ["CableTransport", "CableCore"]),
        .testTarget(name: "CableMacTests", dependencies: ["CableMac", "CableCore"]),
    ]
)
