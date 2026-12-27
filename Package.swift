// swift-tools-version: 6.0
import PackageDescription

// 사진 보관함(PhotoKit)과 화면에 의존하지 않는 핵심 로직. Linux, Windows, macOS 어디서나 테스트할 수 있다.
let package = Package(
    name: "AlbumCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "AlbumCore", targets: ["AlbumCore"])],
    targets: [
        .target(name: "AlbumCore"),
        .testTarget(name: "AlbumCoreTests", dependencies: ["AlbumCore"]),
    ]
)
