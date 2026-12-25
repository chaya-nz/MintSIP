// swift-tools-version:6.2
import Foundation
import PackageDescription

// PJSIP (built by ./build-pjproject.sh) and OpenSSL (from Homebrew) are linked statically, so the finished app
// runs on Macs that don't have either.
let fm = FileManager.default
let brew = ProcessInfo.processInfo.environment["HOMEBREW_PREFIX"]
    ?? (fm.fileExists(atPath: "/opt/homebrew") ? "/opt/homebrew" : "/usr/local")
let pj = "\(Context.packageDirectory)/vendor/pjproject"
let ssl = ["openssl@4", "openssl@3", "openssl"].map { "\(brew)/opt/\($0)" }
    .first { fm.fileExists(atPath: "\($0)/lib/libssl.a") } ?? "\(brew)/opt/openssl@3"

let package = Package(
    name: "MintSIP",
    platforms: [.macOS("27.0")],  // the Homebrew OpenSSL it links is built for macOS 27
    targets: [
        .target(
            name: "CPJSIP",
            cSettings: [
                .unsafeFlags(["-I\(pj)/include", "-DPJ_AUTOCONF=1", "-DPJ_IS_BIG_ENDIAN=0", "-DPJ_IS_LITTLE_ENDIAN=1"]),
            ]
        ),
        .executableTarget(
            name: "MintSIP",
            dependencies: ["CPJSIP"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .unsafeFlags(["\(pj)/lib/libpjproject.a", "\(ssl)/lib/libssl.a", "\(ssl)/lib/libcrypto.a"]),
                .linkedFramework("AVFoundation"), .linkedFramework("AudioToolbox"),
                .linkedFramework("AudioUnit"), .linkedFramework("CoreAudio"),
                .linkedFramework("CoreMedia"), .linkedFramework("CoreVideo"),
                .linkedFramework("VideoToolbox"), .linkedFramework("Metal"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("CoreServices"), .linkedFramework("Security"), .linkedLibrary("c++"),
            ]
        ),
        .testTarget(
            name: "MintSIPTests",
            dependencies: ["MintSIP", "CPJSIP"]
        ),
    ]
)
