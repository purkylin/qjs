// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription
import CompilerPluginSupport

let package = Package(
    name: "qjs",
    platforms: [.iOS(.v17), .macOS(.v10_15)],
    products: [
        // Products define the executables and libraries a package produces, making them visible to other packages.
        .library(
            name: "qjs",
            targets: ["QuickJS", "qjs", "QuickJSModule"]
        ),
        .library(
            name: "UnknownFields",
            targets: ["UnknownFields"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/scinfu/SwiftSoup", from: "2.11.2"),
        .package(url: "https://github.com/swiftlang/swift-syntax.git", from: "600.0.1"),
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(
            name: "qjs",
            dependencies: ["QuickJS", "QuickJSModule", .product(name: "SwiftSoup", package: "SwiftSoup")],
        ),
        .target(
            name: "QuickJSModule",
            dependencies: ["QuickJS"],
            cSettings: [
                .headerSearchPath(".")
            ],
        ),
        .binaryTarget(name: "QuickJS", url: "https://cdn.9228.eu/QuickJS-0.11.0.xcframework.zip", checksum: "053fcbe3d46141d9abcdc5f8e6e1554c2a0287d9bdb78312386b50fc46c31d3e"),
        // .binaryTarget(name: "QuickJS", path: "../quickjs/QuickJS.xcframework"),
        .testTarget(
            name: "qjsTests",
            dependencies: ["qjs"],
            resources: [
                .copy("dayjs.js")
            ]
        ),
        .target(
            name: "UnknownFields",
            dependencies: ["UnknownFieldsMacros"]
        ),
        .macro(
            name: "UnknownFieldsMacros",
            dependencies: [
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax")
            ]
        ),
        .testTarget(
            name: "UnknownFieldsTests",
            dependencies: [
                "UnknownFields",
                "UnknownFieldsMacros",
                .product(name: "SwiftSyntaxMacrosTestSupport", package: "swift-syntax"),
            ]
        ),
    ]
)
