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
        // Private; pinned to a commit so every build and worktree gets the same one. project.yml pins the same.
        .package(url: "https://github.com/danfoygel/bugfiler", revision: "4ac17546f3508461875c6c0cbccf95516557cbbb"),
    ],
    targets: [
        .target(name: "ThymeBugs", dependencies: [.product(name: "ThymeCore", package: "ThymeKit"),
                                                  .product(name: "BugFilerCore", package: "bugfiler")]),
        .testTarget(name: "ThymeBugsTests", dependencies: ["ThymeBugs"]),
    ]
)
