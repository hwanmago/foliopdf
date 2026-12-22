// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FolioPDF",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "FolioPDFCore",
            targets: ["FolioPDFCore"]
        ),
        .executable(
            name: "FolioPDF",
            targets: ["FolioPDFApp"]
        )
    ],
    targets: [
        .target(
            name: "FolioPDFCore",
            dependencies: [],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedLibrary("z")
            ]
        ),
        .executableTarget(
            name: "FolioPDFApp",
            dependencies: ["FolioPDFCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "FolioPDFCoreTests",
            dependencies: ["FolioPDFCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
