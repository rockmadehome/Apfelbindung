#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

PROJECT="Apfelbindung.xcodeproj"
SCHEME="Apfelbindung"
CONFIG="Release"
APP_NAME="Apfelbindung"

# Apple Silicon (arm64) is the default. Universal (arm64 + x86_64) is an
# explicit manual opt-in: BUILD_ARCHS=universal ./build-pkg.sh
BUILD_ARCHS_INPUT="${BUILD_ARCHS:-arm64}"
BUILD_ARCHS_NORMALIZED="$(printf '%s' "$BUILD_ARCHS_INPUT" | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//')"
case "$BUILD_ARCHS_NORMALIZED" in
    arm64)
        BUILD_ARCHS="arm64"
        REQUIRED_ARCHS="arm64"
        PKG_SUFFIX=""
        VARIANT_LABEL="arm64-only"
        ;;
    universal|"arm64 x86_64"|"x86_64 arm64")
        BUILD_ARCHS="arm64 x86_64"
        REQUIRED_ARCHS="arm64 x86_64"
        PKG_SUFFIX="-universal"
        VARIANT_LABEL="universal"
        ;;
    *)
        echo "Error: unsupported BUILD_ARCHS value: '${BUILD_ARCHS_INPUT}'" >&2
        echo "Supported values: arm64 (default), universal, or \"arm64 x86_64\"." >&2
        exit 1
        ;;
esac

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

PKG_NAME="Apfelbindung-${VERSION}${PKG_SUFFIX}.pkg"
SHA_NAME="${PKG_NAME}.sha256"
echo "Building ${APP_NAME} v${VERSION} (${BUILD_NUM}) for ${BUILD_ARCHS} (${VARIANT_LABEL})..."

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
for REQUIRED_ARCH in $REQUIRED_ARCHS; do
    case " ${ARCHS_FOUND} " in
        *" ${REQUIRED_ARCH} "*) ;;
        *)
            echo "Error: missing ${REQUIRED_ARCH} slice in ${BINARY_PATH} (found: ${ARCHS_FOUND}; expected: ${REQUIRED_ARCHS})" >&2
            if [ "$VARIANT_LABEL" = "universal" ]; then
                echo "Universal builds require both arm64 and x86_64 slices." >&2
            else
                echo "Default builds require an arm64 slice." >&2
            fi
            exit 1
            ;;
    esac
done
for FOUND_ARCH in $ARCHS_FOUND; do
    case " ${REQUIRED_ARCHS} " in
        *" ${FOUND_ARCH} "*) ;;
        *)
            echo "Error: unexpected ${FOUND_ARCH} slice in ${BINARY_PATH} (found: ${ARCHS_FOUND}; expected: ${REQUIRED_ARCHS})" >&2
            if [ "$VARIANT_LABEL" = "arm64-only" ]; then
                echo "Default packages must be arm64-only. Use BUILD_ARCHS=universal for a universal package." >&2
            fi
            exit 1
            ;;
    esac
done
echo "Verified ${VARIANT_LABEL} binary: ${ARCHS_FOUND}"

echo "Creating ${PKG_NAME}..."
productbuild --component "$APP_PATH" /Applications "$PKG_NAME"

shasum -a 256 "$PKG_NAME" > "$SHA_NAME"

echo "Done: ${ROOT}/${PKG_NAME} ($(du -h "$PKG_NAME" | cut -f1))"
echo "Checksum: ${ROOT}/${SHA_NAME}"
cat "$SHA_NAME"
