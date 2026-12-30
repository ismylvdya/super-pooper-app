#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${1:-}" == --install ]]; then
    launcher="$HOME/Applications/SuperPooper.app"
    mkdir -p "$HOME/Applications"
    if [[ -e "$launcher" ]]; then
        echo "A launcher already exists at $launcher. Move it to the Trash before replacing it." >&2
        exit 1
    fi

    staging="$(mktemp -d "$HOME/Applications/.superpooper.XXXXXX")"
    trap 'trash "$staging"' EXIT
    app="$staging/SuperPooper.app"
    osacompile -o "$app" <<'APPLESCRIPT'
on run
    set checkout to read (path to resource "checkout") as «class utf8»
    try
        do shell script "/bin/bash " & quoted form of (checkout & "/scripts/launch-mac.sh")
    on error details
        display alert "SuperPooper could not launch" message details
    end try
end run
APPLESCRIPT
    printf '%s' "$PWD" > "$app/Contents/Resources/checkout"
    iconset="$staging/SuperPooper.iconset"
    mkdir "$iconset"
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" design/icon/AppIcon-light.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
        sips -z "$((2 * size))" "$((2 * size))" design/icon/AppIcon-light.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$iconset" -o "$app/Contents/Resources/applet.icns"
    codesign --force --sign - "$app"
    mv "$app" "$launcher"
    echo "Installed $launcher"
    exit 0
fi

support="$HOME/Library/Application Support/SuperPooper"
wrapper="$support/SuperPooperApp.app"
products="$wrapper/Wrapper"
log="$support/launch.log"
mkdir -p "$products"
ln -sfn Wrapper/SuperPooperApp.app "$wrapper/WrappedBundle"

if ! xcodebuild -project SuperPooper.xcodeproj -scheme SuperPooper -configuration Release \
    -destination 'platform=macOS,variant=iOS' \
    -derivedDataPath .build/DerivedData-mac -clonedSourcePackagesDirPath .build/SourcePackages \
    CONFIGURATION_BUILD_DIR="$products" -allowProvisioningUpdates build > "$log" 2>&1; then
    echo "Xcode could not build SuperPooper. Build log: $log" >&2
    exit 1
fi
open "$wrapper"
