// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Business",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "Swift-Analytics-Engine", path: "../..")],
    targets: [.executableTarget(name: "Business", dependencies: [
        .product(name: "Calculation", package: "Swift-Analytics-Engine"),
        .product(name: "CalculationTool", package: "Swift-Analytics-Engine")
    ])],
    swiftLanguageModes: [.v6]
)
