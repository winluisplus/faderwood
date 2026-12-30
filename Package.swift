// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Faderwood",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "Faderwood", targets: ["Faderwood"])],
    targets: [
        .target(name: "FaderwoodDSP",
                cSettings: [.unsafeFlags(["-O3", "-ffast-math", "-fno-finite-math-only"])],
                linkerSettings: [.linkedFramework("Accelerate"), .linkedFramework("AudioToolbox"), .linkedFramework("AVFoundation")]),
        .target(name: "FaderwoodCore"),
        .target(name: "FaderwoodAudio", dependencies: ["FaderwoodDSP", "FaderwoodCore"]),
        .executableTarget(name: "Faderwood", dependencies: ["FaderwoodAudio", "FaderwoodCore", "FaderwoodDSP"]),
        .testTarget(name: "FaderwoodTests", dependencies: ["FaderwoodDSP", "FaderwoodCore", "FaderwoodAudio", "Faderwood"]),
    ]
)
