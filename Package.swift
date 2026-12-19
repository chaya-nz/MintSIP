// swift-tools-version:6.2
import Foundation
import PackageDescription

// PJSIP and OpenSSL come from Homebrew (`brew install pjproject`) and are linked statically,
// so the finished app runs on Macs that don't have Homebrew.
let fm = FileManager.default
let brew = ProcessInfo.processInfo.environment["HOMEBREW_PREFIX"]
    ?? (fm.fileExists(atPath: "/opt/homebrew") ? "/opt/homebrew" : "/usr/local")
let pj = "\(brew)/opt/pjproject"
let ssl = ["openssl@4", "openssl@3", "openssl"].map { "\(brew)/opt/\($0)" }
    .first { fm.fileExists(atPath: "\($0)/lib/libssl.a") } ?? "\(brew)/opt/openssl@3"

// pjproject's static libraries carry the build triple in their names, e.g. libpjsua-aarch64-apple-darwin25.0.0.a.
let pjSuffix: String = {
    let files = (try? fm.contentsOfDirectory(atPath: "\(pj)/lib")) ?? []
    guard let f = files.first(where: { $0.hasPrefix("libpjsua-") && $0.hasSuffix(".a") }) else { return "" }
    return String(f.dropFirst("libpjsua".count).dropLast(2))
}()

let pjLibs = ["pjsua", "pjsip-ua", "pjsip-simple", "pjsip", "pjmedia-codec", "pjmedia-videodev", "pjmedia-audiodev",
              "pjmedia", "pjnath", "pjlib-util", "pj", "srtp", "resample", "gsmcodec", "speex", "ilbccodec",
              "g7221codec", "yuv", "webrtc"].map { "\(pj)/lib/lib\($0)\(pjSuffix).a" }

let package = Package(
    name: "MintSIP",
    platforms: [.macOS("27.0")],  // the Homebrew PJSIP/OpenSSL it links are built for macOS 27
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
                .unsafeFlags(pjLibs + ["\(ssl)/lib/libssl.a", "\(ssl)/lib/libcrypto.a"]),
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
