// swift-tools-version:6.2
import PackageDescription
let package = Package(
  name: "AsrAB",
  platforms: [.macOS(.v14)],
  dependencies: [.package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.7", traits: [])],
  targets: [.executableTarget(name: "AsrAB", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")], path: "Sources/AsrAB",
                              swiftSettings: [.swiftLanguageMode(.v5)])]
)
