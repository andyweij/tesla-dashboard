#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
output="$(mktemp -d)"
trap 'rm -rf "$output"' EXIT
swiftc ModelYDash/DashReading.swift Checks/ReadingTests.swift -o "$output/reading-tests"
swiftc ModelYDash/ConnectionLog.swift Checks/LogTests.swift -o "$output/log-tests"
swiftc ModelYDash/Trips.swift ModelYDash/TripStore.swift Checks/TripTests.swift -o "$output/trip-tests"
swiftc ModelYDash/Journey.swift Checks/JourneyTests.swift -o "$output/journey-tests"
swiftc ModelYDash/Trips.swift ModelYDash/TripStore.swift ModelYDash/TripDigest.swift ModelYDash/Gemini.swift ModelYDash/DashReading.swift Checks/AnalysisTests.swift -o "$output/analysis-tests"
"$output/trip-tests"
"$output/analysis-tests"
"$output/journey-tests"
"$output/log-tests"
swiftc ModelYDash/SpeedCameras.swift Checks/CameraTests.swift -o "$output/camera-tests"
"$output/camera-tests" ModelYDash/cameras.json
"$output/reading-tests"
# Pairing request tests need SwiftProtobuf: build them as a throwaway package (first run fetches it).
pkg="$output/pairing"
mkdir -p "$pkg/Sources/PairingTests"
cp ModelYDash/MonitorPairing.swift Checks/PairingTests.swift "$pkg/Sources/PairingTests/"
cat > "$pkg/Package.swift" <<EOF
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "PairingTests", platforms: [.macOS(.v13)],
  dependencies: [.package(path: "$PWD/Vendor/TeslaBLEKeyKit")],
  targets: [.executableTarget(name: "PairingTests",
    dependencies: [.product(name: "TeslaBLEKeyKit", package: "TeslaBLEKeyKit")])])
EOF
swift run --package-path "$pkg" -c debug PairingTests
if [[ "$(uname)" == "Darwin" ]] && xcodebuild -version >/dev/null 2>&1; then
  xcodebuild -project ModelYDash.xcodeproj -scheme ModelYDash \
    -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$output/build" CODE_SIGNING_ALLOWED=NO build
fi
