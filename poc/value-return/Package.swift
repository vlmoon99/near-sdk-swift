// swift-tools-version: 6.2
// Build (swift.org toolchain 6.4.3 on PATH, run from this directory):
//   swift build -c release --build-system native \
//     --triple wasm32-unknown-none-wasm --toolset toolset.json
// Output: .build/wasm32-unknown-none-wasm/release/ValueReturn.wasm
import PackageDescription

let package = Package(
    name: "ValueReturn",
    targets: [
        // libc symbols that Embedded Swift needs on wasm32-none (allocator, memcpy, ...).
        .target(name: "NearRuntime"),
        .executableTarget(
            name: "ValueReturn",
            dependencies: ["NearRuntime"],
            swiftSettings: [.enableExperimentalFeature("Extern")]
        ),
    ]
)
