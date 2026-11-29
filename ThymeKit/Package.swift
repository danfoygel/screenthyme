// swift-tools-version: 6.2
import PackageDescription

// Pure, platform-independent logic shared by the app and the monitor extension.
// No FamilyControls, DeviceActivity or CloudKit here, so `swift test` runs on the Mac.
let package = Package(
    name: "ThymeKit",
    platforms: [.iOS("26.4"), .macOS(.v26)],
    products: [
        .library(name: "ThymeCore", targets: ["ThymeCore"]),
        .library(name: "ThymeBugs", targets: ["ThymeBugs"]),
        .executable(name: "thyme-inspect", targets: ["thyme-inspect"]),
    ],
    dependencies: [
        // Bug reports as GitHub issues (PLAN.md §18). Private; pinned to a commit so every build and worktree gets the
        // same one.
        .package(url: "https://github.com/danfoygel/bugfiler", revision: "4ac17546f3508461875c6c0cbccf95516557cbbb"),
    ],
    targets: [
        .target(name: "ThymeCore"),
        // The app's side of bug reports, on BugFiler. Not in ThymeCore, so the extensions don't link BugFiler.
        .target(name: "ThymeBugs", dependencies: ["ThymeCore", .product(name: "BugFilerCore", package: "bugfiler")]),
        // Runs the reconstruction on a journal copied off a phone (see CLAUDE.md).
        .executableTarget(name: "thyme-inspect", dependencies: ["ThymeCore"]),
        .testTarget(name: "ThymeCoreTests", dependencies: ["ThymeCore"]),
        .testTarget(name: "ThymeBugsTests", dependencies: ["ThymeBugs"]),
    ]
)
