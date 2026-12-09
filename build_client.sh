#!/bin/bash

# ============================================
# POS Tanzania Mobile - Mopos Build Script
# ============================================
# This branch only ships the Mopos flavor for now, so the script just builds
# that one -- no flavor argument needed, only the target.
#
# Usage:
#   ./build_client.sh           # Build APK (default)
#   ./build_client.sh apk       # Build APK
#   ./build_client.sh aab       # Build App Bundle (Play Store)
#   ./build_client.sh ipa       # Build IPA (App Store)
#
# Always passes --dart-define=FLAVOR=mopos alongside --flavor mopos -- the
# native flavor picks the app ID/icon, the dart-define picks ClientsConfig's
# branding/API config at runtime. Keep both in sync here rather than typing
# one-off flutter build commands by hand.

set -e

FLAVOR="mopos"
DISPLAY_NAME="Mopos"
APP_ID="co.tz.mopos.pos"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

print_header() {
    echo ""
    echo -e "${BLUE}============================================${NC}"
    echo -e "${BLUE}  POS Tanzania Mobile - Mopos Builder${NC}"
    echo -e "${BLUE}============================================${NC}"
    echo ""
}

TARGET=${1:-apk}

case "$TARGET" in
    apk|aab|ipa) ;;
    *)
        print_header
        echo -e "${RED}Unknown target: $TARGET (expected apk, aab, or ipa)${NC}"
        exit 1
        ;;
esac

print_header
echo -e "${YELLOW}Building $DISPLAY_NAME ($TARGET)...${NC}"
echo -e "  Flavor: ${GREEN}$FLAVOR${NC}"
echo -e "  App ID: ${GREEN}$APP_ID${NC}"
echo ""

case "$TARGET" in
    apk)
        flutter build apk --flavor "$FLAVOR" --dart-define=FLAVOR="$FLAVOR" --release --android-skip-build-dependency-validation

        output_path="build/app/outputs/flutter-apk/app-${FLAVOR}-release.apk"
        if [ -f "$output_path" ]; then
            mkdir -p "releases"
            release_name="releases/${DISPLAY_NAME}_$(date +%Y%m%d).apk"
            cp "$output_path" "$release_name"

            echo ""
            echo -e "${GREEN}✓ Build successful!${NC}"
            echo -e "  APK: ${BLUE}$release_name${NC}"
            echo -e "  Size: $(du -h "$release_name" | cut -f1)"
        else
            echo -e "${RED}✗ Build failed! APK not found at $output_path${NC}"
            exit 1
        fi
        ;;
    aab)
        flutter build appbundle --flavor "$FLAVOR" --dart-define=FLAVOR="$FLAVOR" --release

        output_path="build/app/outputs/bundle/${FLAVOR}Release/app-${FLAVOR}-release.aab"
        if [ -f "$output_path" ]; then
            echo ""
            echo -e "${GREEN}✓ Build successful!${NC}"
            echo -e "  AAB: ${BLUE}$output_path${NC}"
            echo -e "  Size: $(du -h "$output_path" | cut -f1)"
            echo "  Upload this file to the Play Console production release."
        else
            echo -e "${RED}✗ Build failed! AAB not found at $output_path${NC}"
            exit 1
        fi
        ;;
    ipa)
        flutter build ipa --flavor "$FLAVOR" --dart-define=FLAVOR="$FLAVOR" --release

        if ls build/ios/ipa/*.ipa >/dev/null 2>&1; then
            echo ""
            echo -e "${GREEN}✓ Build successful!${NC}"
            echo -e "  IPA: ${BLUE}$(ls build/ios/ipa/*.ipa)${NC}"
            echo "  Upload via the Transporter app to App Store Connect."
        else
            echo -e "${RED}✗ Build failed! No .ipa found in build/ios/ipa${NC}"
            exit 1
        fi
        ;;
esac
