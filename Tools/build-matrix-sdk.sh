#!/usr/bin/env bash
set -euo pipefail

# Builds MatrixRustSDK (MatrixSDKFFI.xcframework + Swift bindings) into LocalPackages/MatrixRustSDK
# for native macOS (aarch64-apple-darwin) and optionally iOS (aarch64-apple-ios, aarch64-apple-ios-sim).
#
# Usage:
#   ./Tools/build-matrix-sdk.sh               # macOS + iOS + iOS Simulator
#   ./Tools/build-matrix-sdk.sh --macos-only  # macOS (Apple Silicon) only (fastest)

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="${WORK_DIR:-/tmp/eywa-sdk-build}"
DEST_DIR="${REPO_ROOT}/LocalPackages/MatrixRustSDK"
SDK_COMMIT="${SDK_COMMIT:-de37014a3e875abd6b018146be77eef131dd74e3}"
PROFILE="${SDK_PROFILE:-reldbg}"

MACOS_ONLY=false
for arg in "$@"; do
    case "$arg" in
        --macos-only) MACOS_ONLY=true ;;
        --release) PROFILE="release" ;;
        *) echo "Unknown argument: $arg" >&2; exit 1 ;;
    esac
done

export PATH="$HOME/.cargo/bin:$PATH"

for cmd in git rustup cargo xcodebuild; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "error: required tool '$cmd' not found in PATH" >&2
        exit 1
    fi
done

if [ "$MACOS_ONLY" = true ]; then
    TARGETS=("aarch64-apple-darwin")
else
    TARGETS=("aarch64-apple-darwin" "aarch64-apple-ios" "aarch64-apple-ios-sim")
fi

echo "==> Ensuring Rust targets are installed: ${TARGETS[*]}"
for t in "${TARGETS[@]}"; do
    rustup target add "$t"
done

SDK_DIR="${WORK_DIR}/matrix-rust-sdk"
if [ ! -d "$SDK_DIR/.git" ]; then
    mkdir -p "$SDK_DIR"
    git -C "$SDK_DIR" init -q
    git -C "$SDK_DIR" remote add origin https://github.com/matrix-org/matrix-rust-sdk.git
fi
echo "==> Checking out matrix-rust-sdk @ ${SDK_COMMIT}..."
git -C "$SDK_DIR" fetch --depth 1 origin "$SDK_COMMIT"
git -C "$SDK_DIR" checkout -q FETCH_HEAD

TARGET_ARGS=()
for t in "${TARGETS[@]}"; do
    TARGET_ARGS+=(--target "$t")
done

echo "==> Building MatrixSDKFFI.xcframework (${PROFILE}) for: ${TARGETS[*]}..."
if [ "$PROFILE" = "release" ]; then
    (cd "$SDK_DIR" && unset SDKROOT && cargo xtask swift build-framework --release "${TARGET_ARGS[@]}" --macos-deployment-target 15.0 --ios-deployment-target 18.0)
else
    (cd "$SDK_DIR" && unset SDKROOT && cargo xtask swift build-framework --profile "$PROFILE" "${TARGET_ARGS[@]}" --macos-deployment-target 15.0 --ios-deployment-target 18.0)
fi

echo "==> Packaging LocalPackages/MatrixRustSDK..."
rm -rf "$DEST_DIR"
mkdir -p "$DEST_DIR/Sources/MatrixRustSDK"
cp -R "${SDK_DIR}/bindings/apple/generated/MatrixSDKFFI.xcframework" "$DEST_DIR/"
cp -R "${SDK_DIR}/bindings/apple/generated/swift/." "$DEST_DIR/Sources/MatrixRustSDK/"

cat << 'EOF' > "$DEST_DIR/Package.swift"
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MatrixRustSDK",
    platforms: [
        .macOS(.v15),
        .iOS(.v18)
    ],
    products: [
        .library(name: "MatrixRustSDK", targets: ["MatrixRustSDK"]),
    ],
    targets: [
        .binaryTarget(name: "MatrixSDKFFI", path: "MatrixSDKFFI.xcframework"),
        .target(name: "MatrixRustSDK", dependencies: [.target(name: "MatrixSDKFFI")])
    ],
    swiftLanguageModes: [.v5]
)
EOF

echo "==> Done! LocalPackages/MatrixRustSDK is ready."
