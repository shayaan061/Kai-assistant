// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Kai",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Kai", targets: ["Kai"])],
    targets: [.executableTarget(name: "Kai")]
)
