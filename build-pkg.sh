#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

PROJECT="Apfelbindung.xcodeproj"
SCHEME="Apfelbindung"
CONFIG="Release"
APP_NAME="Apfelbindung"
BUILD_ARCHS="${BUILD_ARCHS:-arm64 x86_64}"

if [ -n "${MARKETING_VERSION_OVERRIDE:-}" ]; then
    VERSION="$MARKETING_VERSION_OVERRIDE"
else
    VERSION=$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" -showBuildSettings 2>/dev/null \
        | grep -m1 'MARKETING_VERSION' | awk '{print $3}')
fi
BUILD_NUM=$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" -showBuildSettings 2>/dev/null \
    | grep -m1 'CURRENT_PROJECT_VERSION' | awk '{print $3}')

if [ -z "$VERSION" ]; then
    echo "Error: Could not determine version from Xcode project" >&2
    exit 1
fi

PKG_NAME="Apfelbindung-${VERSION}.pkg"
SHA_NAME="${PKG_NAME}.sha256"
echo "Building ${APP_NAME} v${VERSION} (${BUILD_NUM}) for ${BUILD_ARCHS}..."

xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" clean build \
    ARCHS="$BUILD_ARCHS" \
    VALID_ARCHS="$BUILD_ARCHS" \
    ONLY_ACTIVE_ARCH=NO \
    MARKETING_VERSION="$VERSION" \
    CURRENT_PROJECT_VERSION="$BUILD_NUM"

BUILT=$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" -showBuildSettings 2>/dev/null \
    | grep -m1 'BUILT_PRODUCTS_DIR' | awk '{print $3}')

APP_PATH="${BUILT}/${APP_NAME}.app"
if [ ! -d "$APP_PATH" ]; then
    echo "Error: ${APP_NAME}.app not found at ${BUILT}" >&2
    exit 1
fi

BINARY_PATH="${APP_PATH}/Contents/MacOS/${APP_NAME}"
if [ ! -f "$BINARY_PATH" ]; then
    echo "Error: ${APP_NAME} binary not found at ${BINARY_PATH}" >&2
    exit 1
fi

ARCHS_FOUND="$(lipo -archs "$BINARY_PATH")"
case " ${ARCHS_FOUND} " in
    *" arm64 "*) ;;
    *) echo "Error: missing arm64 slice in ${BINARY_PATH} (found: ${ARCHS_FOUND})" >&2; exit 1 ;;
esac
case " ${ARCHS_FOUND} " in
    *" x86_64 "*) ;;
    *) echo "Error: missing x86_64 slice in ${BINARY_PATH} (found: ${ARCHS_FOUND})" >&2; exit 1 ;;
esac
echo "Verified universal binary: ${ARCHS_FOUND}"

echo "Creating ${PKG_NAME}..."
productbuild --component "$APP_PATH" /Applications "$PKG_NAME"

shasum -a 256 "$PKG_NAME" > "$SHA_NAME"

echo "Done: ${ROOT}/${PKG_NAME} ($(du -h "$PKG_NAME" | cut -f1))"
echo "Checksum: ${ROOT}/${SHA_NAME}"
cat "$SHA_NAME"
