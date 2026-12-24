// swift-tools-version: 5.9
import PackageDescription
import Foundation

let vlcTarget: Target
if let path = ProcessInfo.processInfo.environment["FLUX_VLCKIT_PATH"] {
    vlcTarget = .binaryTarget(name: "VLCKit", path: path)
} else {
    vlcTarget = .binaryTarget(
        name: "VLCKit",
        url: "https://download.videolan.org/cocoapods/unstable/VLCKit-4.0-20261209-2142.zip",
        checksum: "d24dd8461168aa5a6e5f5248b0d21bd6dcf91345115c966da2edb19c8c480aa5"
    )
}

let package = Package(
    name: "FLUX",
    platforms: [.iOS(.v16)],
    products: [.library(name: "FLUX", targets: ["FLUX"])],
    targets: [
        .target(name: "CMonocypher", path: "Vendor/CMonocypher",
                exclude: ["LICENCE.md"], publicHeadersPath: "include"),
        .target(name: "FLUX", dependencies: ["VLCKit", "CMonocypher"], path: "Sources", resources: [.copy("Resources")]),
        vlcTarget
    ]
)
