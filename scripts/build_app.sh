#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="InterviewCopilot"
BUILD_DIR="$PROJECT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
USER_APP_BUNDLE="$HOME/Applications/$APP_NAME.app"
BUNDLE_ID="com.miguelangel.interviewcopilot"

# Support environments where CommandLineTools is installed without Xcode.app
if [[ -d "/Library/Developer/CommandLineTools" ]] && ! xcode-select -p >/dev/null 2>&1; then
    export DEVELOPER_DIR="/Library/Developer/CommandLineTools"
    SWIFTC_BIN="/Library/Developer/CommandLineTools/usr/bin/swiftc"
    SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
else
    SWIFTC_BIN="$(command -v swiftc)"
    SDK_PATH="$(xcrun --show-sdk-path)"
fi

export TMPDIR="/tmp"
MODULE_CACHE="/tmp/interviewcopilot-module-cache"
mkdir -p "$MODULE_CACHE" "$BUILD_DIR"

echo "==> Compilando $APP_NAME (release arm64, macOS 15+)..."
cd "$PROJECT_DIR"

SWIFT_FILES=()
while IFS= read -r -d '' file; do
    SWIFT_FILES+=("$file")
done < <(find "$PROJECT_DIR/Sources/InterviewCopilot" -name '*.swift' -print0 | sort -z)

BIN_PATH="$BUILD_DIR/$APP_NAME-bin"
"$SWIFTC_BIN" \
    -O \
    -parse-as-library \
    -swift-version 5 \
    -target arm64-apple-macosx15.0 \
    -sdk "$SDK_PATH" \
    -module-cache-path "$MODULE_CACHE" \
    -module-name "$APP_NAME" \
    -framework ScreenCaptureKit \
    -framework Speech \
    -framework Translation \
    -framework AVFoundation \
    -framework CoreMedia \
    -framework CoreGraphics \
    -framework PDFKit \
    -framework Carbon \
    -framework AppKit \
    -framework SwiftUI \
    "${SWIFT_FILES[@]}" \
    -o "$BIN_PATH"

if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: no se encontró el binario compilado en $BIN_PATH"
    exit 1
fi

echo "==> Empaquetando $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

echo "==> Generando icono de la app..."
"$SWIFTC_BIN" \
    -target arm64-apple-macosx15.0 \
    -sdk "$SDK_PATH" \
    -module-cache-path "$MODULE_CACHE" \
    -framework AppKit \
    -framework CoreGraphics \
    "$PROJECT_DIR/scripts/generate_icon.swift" \
    -o "$BUILD_DIR/generate_icon"
"$BUILD_DIR/generate_icon" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -f "$BUILD_DIR/generate_icon"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>es</string>
    <key>CFBundleDisplayName</key>
    <string>InterviewCopilot</string>
    <key>CFBundleExecutable</key>
    <string>InterviewCopilot</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>InterviewCopilot</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1.0</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>InterviewCopilot transcribe localmente en tu Mac el audio en inglés de tu entrevista para traducirlo al español.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>InterviewCopilot usa tu micrófono opcionalmente si activas la transcripción de tus propias respuestas.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>InterviewCopilot captura únicamente el audio del sistema (Zoom, Meet, Teams) para traducir al entrevistador en tiempo real sin drivers virtuales.</string>
</dict>
</plist>
EOF

echo "==> Firmando aplicación (ad-hoc)..."
codesign --force --deep --sign - "$APP_BUNDLE"

if [[ -d "$HOME/Applications" ]]; then
    echo "==> Actualizando copia instalada en $USER_APP_BUNDLE..."
    rm -rf "$USER_APP_BUNDLE"
    cp -R "$APP_BUNDLE" "$USER_APP_BUNDLE"
fi

echo ""
echo "Listo: $APP_BUNDLE"
