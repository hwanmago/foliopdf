#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="FolioPDF"
INSTALL_DIR="${HOME}/Applications"
BUILD_BUNDLE="${PROJECT_DIR}/build/${APP_NAME}.app"
INSTALL_BUNDLE="${INSTALL_DIR}/${APP_NAME}.app"
ICON_SOURCE="${PROJECT_DIR}/Assets/AppIcon-source.png"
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
if [[ ! -f "${ICON_SOURCE}" ]]; then
    echo "ERROR: Icon source not found at ${ICON_SOURCE}" >&2
    exit 1
fi
rm -rf "${BUILD_BUNDLE}" "${ICONSET_DIR}"
mkdir -p "${BUILD_BUNDLE}/Contents/MacOS" "${BUILD_BUNDLE}/Contents/Resources" "${ICONSET_DIR}"

cat > "${ICON_SCRIPT}" << 'SWIFT'
import AppKit
import CoreGraphics

let srcPath = CommandLine.arguments[1]
let outDir = CommandLine.arguments[2]

guard let nsImage = NSImage(contentsOfFile: srcPath),
      let tiff = nsImage.tiffRepresentation,
      let srcRep = NSBitmapImageRep(data: tiff),
      let cgImage = srcRep.cgImage else {
    fputs("ERROR: Failed to load icon source at \(srcPath)\n", stderr)
    exit(1)
}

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
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: item.px, height: item.px)
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.clear(CGRect(x: 0, y: 0, width: s, height: s))

    let inset = s * 0.0977
    let tile = s - inset * 2
    let corner = tile * 0.2237
    let bgRect = CGRect(x: inset, y: inset, width: tile, height: tile)
    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    if item.px >= 32 {
        cg.saveGState()
        cg.setShadow(
            offset: CGSize(width: 0, height: -s * 0.012),
            blur: s * 0.024,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.24)
        )
        cg.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        cg.addPath(bgPath)
        cg.fillPath()
        cg.restoreGState()
    }

    cg.saveGState()
    cg.addPath(bgPath)
    cg.clip()
    cg.interpolationQuality = .high
    cg.draw(cgImage, in: bgRect)
    cg.restoreGState()

    cg.saveGState()
    let rimWidth = max(0.75, s * 0.0025)
    let rimRect = bgRect.insetBy(dx: rimWidth / 2, dy: rimWidth / 2)
    let rimPath = CGPath(
        roundedRect: rimRect,
        cornerWidth: max(0, corner - rimWidth / 2),
        cornerHeight: max(0, corner - rimWidth / 2),
        transform: nil
    )
    cg.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.26))
    cg.setLineWidth(rimWidth)
    cg.addPath(rimPath)
    cg.strokePath()
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    let data = rep.representation(using: .png, properties: [:])!
    try data.write(to: URL(fileURLWithPath: "\(outDir)/\(item.name)"))
}
SWIFT

swift "${ICON_SCRIPT}" "${ICON_SOURCE}" "${ICONSET_DIR}"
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
    <string>1.1.1</string>
    <key>CFBundleVersion</key>
    <string>3</string>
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
touch "${INSTALL_BUNDLE}"

LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "${LSREG}" ]]; then
    "${LSREG}" -f "${INSTALL_BUNDLE}" || true
fi

echo "Done: ${INSTALL_BUNDLE}"
