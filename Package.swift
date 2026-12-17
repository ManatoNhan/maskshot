// swift-tools-version: 6.0
import PackageDescription

// Apple Intelligence（FoundationModels）は macOS 26 から。macOS 15 でも起動できるよう、弱くリンクする
let weakFoundationModels: LinkerSetting = .unsafeFlags(["-Xlinker", "-weak_framework", "-Xlinker", "FoundationModels"])

let package = Package(
    name: "MaskShot",
    platforms: [.macOS(.v15)],
    targets: [
        // UI に依存しないロジック（テスト対象）
        .target(
            name: "MaskShotCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // メニューバー常駐アプリ本体
        .executableTarget(
            name: "MaskShot",
            dependencies: ["MaskShotCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("Carbon"), weakFoundationModels]
        ),
        // 検出率の評価（ダミー画像の生成と採点）。アプリには含めない
        .target(
            name: "MaskShotEvaluation",
            dependencies: ["MaskShotCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "maskshot-eval",
            dependencies: ["MaskShotCore", "MaskShotEvaluation"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [weakFoundationModels]
        ),
        .testTarget(
            name: "MaskShotCoreTests",
            dependencies: ["MaskShotCore", "MaskShotEvaluation"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
