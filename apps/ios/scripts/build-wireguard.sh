#!/usr/bin/env bash
# Vendors WireGuardKit (Swift + C, MIT) from a pinned wireguard-apple tag into
# apps/ios/Vendor/WireGuardKit, and builds wireguard-go for iOS (device + Apple Silicon
# simulator) into Vendor/WireGuardKit/WireGuardKitGo.xcframework (gitignored).
# Needs Go. Run from anywhere: `make ios-wg`. Re-run only to update WireGuard.
set -euo pipefail
WG_APPLE_TAG="1.0.16-27"
WG_APPLE_URL="https://git.zx2c4.com/wireguard-apple"
IOS="$(cd "$(dirname "$0")/.." && pwd)"
PKG="$IOS/Vendor/WireGuardKit"
MIN_IOS="17.0"

command -v go >/dev/null || { echo "Go is required: brew install go" >&2; exit 1; }
WORK="$(mktemp -d)"
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT

git clone -q --depth 1 --branch "$WG_APPLE_TAG" "$WG_APPLE_URL" "$WORK/src"
SRC="$WORK/src/Sources"

# 1. Swift and C sources, unmodified.
mkdir -p "$PKG/Sources"
rm -rf "$PKG/Sources/WireGuardKit" "$PKG/Sources/WireGuardKitC"
cp -R "$SRC/WireGuardKit" "$SRC/WireGuardKitC" "$PKG/Sources/"
# Newer SDKs build C modules strictly: the header uses u_int32_t / u_char without this.
sed -i '' 's|^#include "key.h"$|#include <sys/types.h>\n#include "key.h"|' "$PKG/Sources/WireGuardKitC/WireGuardKitC.h"
grep -q '<sys/types.h>' "$PKG/Sources/WireGuardKitC/WireGuardKitC.h"
cp "$WORK/src/COPYING" "$PKG/COPYING"
echo "$WG_APPLE_TAG" > "$PKG/VERSION"

# 2. wireguard-go with the runtime patch upstream applies (timers count device sleep).
GOROOT_PATCHED="$WORK/goroot"
rsync -a --exclude=pkg/obj/go-build "$(go env GOROOT)/" "$GOROOT_PATCHED/"
chmod -R u+w "$GOROOT_PATCHED"
for diff in "$SRC"/WireGuardKitGo/goruntime-*.diff; do
  patch -p1 -f -N -r- -d "$GOROOT_PATCHED" < "$diff"
done

build_slice() { # sdk, clang target, out
  local sdk_path; sdk_path="$(xcrun --sdk "$1" --show-sdk-path)"
  (cd "$SRC/WireGuardKitGo" &&
    GOROOT="$GOROOT_PATCHED" CGO_ENABLED=1 GOOS=ios GOARCH=arm64 \
    CC="$(xcrun --sdk "$1" --find clang)" \
    CGO_CFLAGS="-isysroot $sdk_path -target $2 -arch arm64" \
    CGO_LDFLAGS="-isysroot $sdk_path -target $2 -arch arm64" \
    "$GOROOT_PATCHED/bin/go" build -ldflags=-w -trimpath -buildmode c-archive -o "$3/libwg-go.a")
  rm -f "$3/libwg-go.h"
}
build_slice iphoneos "arm64-apple-ios$MIN_IOS" "$WORK/device"
build_slice iphonesimulator "arm64-apple-ios$MIN_IOS-simulator" "$WORK/sim"

# Headers in a folder named after the module: Xcode copies every static xcframework's
# headers into one include/ dir, where a top-level module.modulemap clashes with QasaFFI's.
HEADERS="$WORK/headers"
mkdir -p "$HEADERS/WireGuardKitGo"
cp "$SRC/WireGuardKitGo/wireguard.h" "$SRC/WireGuardKitGo/module.modulemap" "$HEADERS/WireGuardKitGo/"

OUT="$PKG/WireGuardKitGo.xcframework"
rm -rf "$OUT"
xcodebuild -create-xcframework \
  -library "$WORK/device/libwg-go.a" -headers "$HEADERS" \
  -library "$WORK/sim/libwg-go.a" -headers "$HEADERS" \
  -output "$OUT" >/dev/null
echo "built $OUT ($WG_APPLE_TAG)"
