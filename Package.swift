// swift-tools-version: 5.9
// REQ-706 — SPM build replaces the raw `swiftc` call.
// REQ-707 — the dependency rule is encoded here, so a violating import fails compilation.
//
// Dependencies point INWARD only:
//
//     MDWatchApp  (composition root)
//        |  |  |  \
//        |  |  |   MDUI ------> MDBridge --\
//        |  |  \                            > MDCore   (no platform imports)
//        |  \   MDPlatform ----------------/
//        \___________________________________/
//
// MDCore imports nothing platform-specific — not AppKit, not WebKit.
// It may never depend on MDUI, MDBridge, MDPlatform or MDWatchApp.

import PackageDescription

let package = Package(
    name: "MDWatch",
    platforms: [.macOS(.v13)],
    targets: [
        // Domain. Foundation only. REQ-702.
        .target(name: "MDCore"),

        // Platform adapters conforming to MDCore's ports. Foundation only — no AppKit. REQ-704.
        .target(name: "MDPlatform", dependencies: ["MDCore"]),

        // WKWebView transport for the editor. REQ-701, REQ-703.
        .target(name: "MDBridge", dependencies: ["MDCore"]),

        // AppKit views. TRANSITIONAL — deleted when REQ-1201 moves the UI to the web layer.
        .target(name: "MDUI", dependencies: ["MDCore", "MDBridge"]),

        // Composition root: wiring only. REQ-701 step 1.7.
        .executableTarget(
            name: "MDWatchApp",
            dependencies: ["MDCore", "MDPlatform", "MDBridge", "MDUI"]
        ),

        // REQ-801 — unit tests for the portable core, against fakes.
        .testTarget(name: "MDCoreTests", dependencies: ["MDCore"]),
        .testTarget(name: "MDPlatformTests", dependencies: ["MDPlatform", "MDCore"]),
    ]
)
