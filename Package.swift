// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "InterviewCopilot",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "InterviewCopilot", targets: ["InterviewCopilot"])
    ],
    targets: [
        .executableTarget(
            name: "InterviewCopilot",
            path: "Sources/InterviewCopilot",
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Speech"),
                .linkedFramework("Translation"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("AppKit")
            ]
        )
    ]
)
