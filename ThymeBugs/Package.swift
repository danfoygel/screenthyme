// swift-tools-version: 6.2
import PackageDescription

// The app's side of bug reports, on BugFiler (PLAN.md §18): ScreenThyme's settings for it and the old queue's
// migration. Its own package, so ThymeKit (and its tests and thyme-inspect) never needs the private BugFiler; only the
// app links it.
let package = Package(
    name: "ThymeBugs",
    platforms: [.iOS("26.4"), .macOS(.v26)],
    products: [
        .library(name: "ThymeBugs", targets: ["ThymeBugs"]),
    ],
    dependencies: [
        .package(path: "../ThymeKit"),
        // Private. Fixes within 0.3 only, so every build and worktree gets the same API; project.yml asks the same.
        .package(url: "https://github.com/danfoygel/bugfiler", .upToNextMinor(from: "0.4.0")),
    ],
    targets: [
        .target(name: "ThymeBugs", dependencies: [.product(name: "ThymeCore", package: "ThymeKit"),
                                                  .product(name: "BugFilerCore", package: "bugfiler")]),
        .testTarget(name: "ThymeBugsTests", dependencies: ["ThymeBugs"]),
    ]
)
