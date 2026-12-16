// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "TowerNative",
  platforms: [.macOS(.v14)],
  dependencies: [
    .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.6")
  ],
  targets: [
    .executableTarget(name: "TowerNative", dependencies: ["SwiftTerm"], path: "Sources")
  ]
)
