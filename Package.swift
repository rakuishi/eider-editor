// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "EiderEditor",
    platforms: [.macOS(.v26)],
    // アプリ本体は EiderEditor.xcodeproj でビルドする。ここは UI に依存しない部品とそのテストだけ
    products: [
        .library(name: "EiderCore", targets: ["EiderCore"]),
    ],
    targets: [
        // UI に依存しない中核ロジック（行インデックス・差分・複数カーソル）
        .target(name: "EiderCore"),
        .testTarget(name: "EiderCoreTests", dependencies: ["EiderCore"]),
    ],
    swiftLanguageModes: [.v6]
)
