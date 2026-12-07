// swift-tools-version: 5.9
import PackageDescription

// sherpa-onnx v2.0.3 static xcframework (MinimumOS 13.0) plus the onnxruntime 1.28.2 static xcframework it was built
// against (MinimumOS 13.0). Upstream's own Package.swift pins onnxruntime-libs 1.28.1 binaries whose objects are
// minos 15.1, which would force the app above iOS 15.0. Neither binary contains FFmpeg.
let package = Package(
    name: "SherpaOnnxKit",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "SherpaOnnxKit", targets: ["SherpaOnnxKit"]),
    ],
    targets: [
        .binaryTarget(
            name: "sherpa-onnx",
            url: "https://github.com/k2-fsa/sherpa-onnx/releases/download/xcframework/sherpa-onnx-v2.0.3-ios-static.xcframework.zip",
            checksum: "36603efc0908a18a3b4b5ec1a81a15accddbe9948720bf4d931ee14506f42481"
        ),
        .binaryTarget(
            name: "onnxruntime",
            url: "https://github.com/csukuangfj/onnxruntime-libs/releases/download/v1.28.2/onnxruntime-ios-static-xcframework-1.28.2.xcframework.zip",
            checksum: "2c2299acbb461d26d4bac4bc85985d40e7c7177ed6072703ae0846d88b0b4599"
        ),
        .target(
            name: "SherpaOnnxKit",
            dependencies: ["sherpa-onnx", "onnxruntime"],
            linkerSettings: [.linkedLibrary("c++")]
        ),
    ]
)
