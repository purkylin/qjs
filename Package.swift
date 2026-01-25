// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "qjs",
    platforms: [.iOS(.v17), .macOS(.v10_15)],
    products: [
        // Products define the executables and libraries a package produces, making them visible to other packages.
        .library(
            name: "qjs",
            targets: ["QuickJS", "qjs", "QuickJSModule"]
        ),
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(
            name: "qjs",
            dependencies: ["QuickJS", "QuickJSModule"],
        ),
        .target(
            name: "QuickJSModule",
            dependencies: ["QuickJS"],
            cSettings: [
                .headerSearchPath(".")
            ],
        ),
        .binaryTarget(name: "QuickJS", path: "../quickjs/QuickJS.xcframework"),
        .testTarget(
            name: "qjsTests",
            dependencies: ["qjs"],
            resources: [
                .copy("dayjs.js")
            ]
        ),
    ]
)
