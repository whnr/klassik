// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LinuxProbe",
    targets: [
        .target(name: "Klassik", path: "Klassik"),
        .target(name: "KlassikEngine", path: "KlassikEngine"),
        .testTarget(name: "ProbeTests", dependencies: ["Klassik", "KlassikEngine"], path: "Tests"),
    ])
