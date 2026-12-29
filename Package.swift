// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Najimacs",
    platforms: [.macOS(.v14)],
    dependencies: [
        // ターミナルペインの端末エミュレータ。1.20 以前には、細工された出力でアプリが落ちる脆弱性がある。
        // Metal シェーダーを含むので、「--build-system native」を付けて組み立てる（付けないと、別途ダウンロードする
        // Metal Toolchain が要る）。Metal での描画は使わないので、アプリにリソースバンドルは要らない。
        // 1.99 以降は 2.0 の先行版で、API が大きく変わっている。
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", .upToNextMinor(from: "1.21.0")),
    ],
    targets: [
        // SKK の変換エンジンと辞書。独立した入力方式（IM）にも使えるよう、AppKit にもエディタにも依存させない。
        .target(name: "SKKCore"),
        .target(name: "NajimacsKit", dependencies: ["SKKCore", .product(name: "SwiftTerm", package: "SwiftTerm")]),
        .executableTarget(name: "Najimacs", dependencies: ["NajimacsKit"]),
        .testTarget(name: "SKKCoreTests", dependencies: ["SKKCore"]),
        .testTarget(name: "NajimacsKitTests", dependencies: ["NajimacsKit", "SKKCore"]),
    ]
)
