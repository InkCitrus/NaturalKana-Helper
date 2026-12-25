// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "NaturalSuggestCore", platforms: [.macOS(.v13)],
    products: [.library(name: "NaturalSuggestCore", targets: ["NaturalSuggestCore"]),
               .library(name: "NaturalSuggestUI", targets: ["NaturalSuggestUI"]),
               .executable(name: "NaturalKanaHelper", targets: ["NaturalKanaHelper"]),
               .executable(name: "natural-suggest", targets: ["NaturalSuggestCLI"])],
    targets: [.target(name: "NaturalSuggestCore", dependencies: [], resources: [.copy("Resources/Languages"), .copy("Resources/ui_strings.json")]),
              .target(name: "NaturalSuggestUI", dependencies: ["NaturalSuggestCore"]),
              .executableTarget(name: "NaturalSuggestCLI", dependencies: ["NaturalSuggestCore"]),
              // Mac menu-bar helper; tools/build_standalone_helper.sh wraps it in a signed app with Info.plist.
              .executableTarget(name: "NaturalKanaHelper", dependencies: ["NaturalSuggestUI", "NaturalSuggestCore"],
                                exclude: ["Info.plist"]),
              .testTarget(name: "NaturalSuggestCoreTests", dependencies: ["NaturalSuggestCore", "NaturalSuggestUI"])])
