// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Conectado",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Conectado",
            path: "Sources/Conectado",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Intents"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("CoreLocation"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMediaIO"),
                .linkedFramework("CoreImage"),
            ]
        )
    ]
)
