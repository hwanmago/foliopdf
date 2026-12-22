#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="FolioPDF"
INSTALL_DIR="${HOME}/Applications"
BUILD_BUNDLE="${PROJECT_DIR}/build/${APP_NAME}.app"
INSTALL_BUNDLE="${INSTALL_DIR}/${APP_NAME}.app"
ICONSET_DIR="${PROJECT_DIR}/build/${APP_NAME}.iconset"
ICON_SCRIPT="${PROJECT_DIR}/build/generate_icon.swift"

cleanup() {
    rm -rf "${ICONSET_DIR}" "${ICON_SCRIPT}"
}
trap cleanup EXIT

echo "1/5 Building release binary..."
cd "${PROJECT_DIR}"
swift build -c release \
    -Xswiftc -file-prefix-map -Xswiftc "${PROJECT_DIR}=." \
    -Xswiftc -debug-prefix-map -Xswiftc "${PROJECT_DIR}=."

BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
    echo "ERROR: Release binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "2/5 Generating app icon..."
rm -rf "${BUILD_BUNDLE}" "${ICONSET_DIR}"
mkdir -p "${BUILD_BUNDLE}/Contents/MacOS" "${BUILD_BUNDLE}/Contents/Resources" "${ICONSET_DIR}"

cat > "${ICON_SCRIPT}" << 'SWIFT'
import AppKit
import CoreGraphics

let outDir = CommandLine.arguments[1]
let sizes: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for item in sizes {
    let s = CGFloat(item.px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: item.px,
        pixelsHigh: item.px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    let inset = s * 0.08
    let bgRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: s * 0.2, cornerHeight: s * 0.2, transform: nil)
    cg.saveGState()
    cg.addPath(bgPath)
    cg.clip()
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let colors = [
        CGColor(srgbRed: 0.14, green: 0.34, blue: 0.86, alpha: 1.0),
        CGColor(srgbRed: 0.07, green: 0.19, blue: 0.56, alpha: 1.0)
    ] as CFArray
    let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 1.0])!
    cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])
    cg.restoreGState()

    // White document sheet
    let docW = s * 0.48
    let docH = s * 0.60
    let docX = (s - docW) / 2
    let docY = (s - docH) / 2
    let docRect = CGRect(x: docX, y: docY, width: docW, height: docH)
    let docPath = CGPath(roundedRect: docRect, cornerWidth: s * 0.04, cornerHeight: s * 0.04, transform: nil)
    cg.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.96))
    cg.addPath(docPath)
    cg.fillPath()

    // Subtle text lines
    cg.setFillColor(CGColor(srgbRed: 0.16, green: 0.33, blue: 0.78, alpha: 0.28))
    let lineH = max(1, s * 0.032)
    let lineX = docX + docW * 0.16
    let widths: [CGFloat] = [0.68, 0.54, 0.62, 0.42]
    for (idx, wFrac) in widths.enumerated() {
        let ly = docY + docH * (0.72 - CGFloat(idx) * 0.15)
        let lRect = CGRect(x: lineX, y: ly, width: docW * wFrac, height: lineH)
        let lPath = CGPath(roundedRect: lRect, cornerWidth: lineH / 2, cornerHeight: lineH / 2, transform: nil)
        cg.addPath(lPath)
        cg.fillPath()
    }

    // Accent edit cursor bar
    cg.setFillColor(CGColor(srgbRed: 0.95, green: 0.35, blue: 0.22, alpha: 1.0))
    let barRect = CGRect(x: docX + docW * 0.62, y: docY + docH * 0.18, width: max(1.5, s * 0.045), height: docH * 0.18)
    let barPath = CGPath(roundedRect: barRect, cornerWidth: barRect.width / 2, cornerHeight: barRect.width / 2, transform: nil)
    cg.addPath(barPath)
    cg.fillPath()

    NSGraphicsContext.restoreGraphicsState()
    let data = rep.representation(using: .png, properties: [:])!
    try data.write(to: URL(fileURLWithPath: "\(outDir)/\(item.name)"))
}
SWIFT

swift "${ICON_SCRIPT}" "${ICONSET_DIR}"
iconutil -c icns "${ICONSET_DIR}" -o "${BUILD_BUNDLE}/Contents/Resources/AppIcon.icns"

echo "3/5 Assembling ${APP_NAME}.app..."
cp "${BIN_PATH}" "${BUILD_BUNDLE}/Contents/MacOS/${APP_NAME}"
strip -S -x "${BUILD_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${BUILD_BUNDLE}/Contents/MacOS/${APP_NAME}"

cat > "${BUILD_BUNDLE}/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>FolioPDF</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.hwanmago.foliopdf</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>FolioPDF</string>
    <key>CFBundleDisplayName</key>
    <string>FolioPDF</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1.0</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>PDF Document</string>
            <key>CFBundleTypeRole</key>
            <string>Editor</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>com.adobe.pdf</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
PLIST

echo "4/5 Ad-hoc signing..."
codesign --force --deep --sign - "${BUILD_BUNDLE}"
codesign --verify --deep --strict "${BUILD_BUNDLE}"

echo "5/5 Installing to ${INSTALL_BUNDLE}..."
mkdir -p "${INSTALL_DIR}"
rm -rf "${INSTALL_BUNDLE}"
cp -R "${BUILD_BUNDLE}" "${INSTALL_BUNDLE}"
rm -rf "${PROJECT_DIR}/build"

LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "${LSREG}" ]]; then
    "${LSREG}" -f "${INSTALL_BUNDLE}" || true
fi

echo "Done: ${INSTALL_BUNDLE}"
