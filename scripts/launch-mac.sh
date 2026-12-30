#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${1:-}" == --install ]]; then
    launcher="$HOME/Applications/SuperPooperApp.app"
    mkdir -p "$HOME/Applications"
    if [[ -e "$launcher" ]]; then
        echo "A launcher already exists at $launcher. Move it to the Trash before replacing it." >&2
        exit 1
    fi

    staging="$(mktemp -d "$HOME/Applications/.superpooper.XXXXXX")"
    trap 'trash "$staging"' EXIT
    app="$staging/SuperPooperApp.app"
    osacompile -o "$app" <<'APPLESCRIPT'
on run
    set checkout to read (path to resource "checkout") as «class utf8»
    try
        do shell script "/bin/bash " & quoted form of (checkout & "/scripts/launch-mac.sh")
    on error details
        display alert "SuperPooperApp could not launch" message details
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

support="$HOME/Library/Application Support/SuperPooper/Mac Launcher"
installs="$support/Builds"
derived="$PWD/.build/DerivedData-mac"
log="$support/launch.log"
mkdir -p "$installs"

if ! xcodebuild -project SuperPooper.xcodeproj -scheme SuperPooper -configuration Release \
    -destination 'platform=macOS,variant=iOS' \
    -derivedDataPath "$derived" -clonedSourcePackagesDirPath .build/SourcePackages \
    -allowProvisioningUpdates build > "$log" 2>&1; then
    echo "Xcode could not build SuperPooperApp. Build log: $log" >&2
    exit 1
fi

product="$derived/Build/Products/Release-iphoneos/SuperPooperApp.app"
build_id="$(codesign -dv --verbose=4 "$product" 2>&1 | awk -F= '$1 == "CDHash" {print $2}')"
if [[ -z "$build_id" ]]; then
    echo "The SuperPooperApp build has no code signature. Build log: $log" >&2
    exit 1
fi

# Keep Xcode products outside the app that macOS registers for launch.
install_dir="$installs/$build_id"
wrapper="$install_dir/SuperPooperApp.app"
if [[ ! -d "$wrapper" ]]; then
    staging="$(mktemp -d "$support/.install.XXXXXX")"
    trap 'trash "$staging"' EXIT
    staged_app="$staging/SuperPooperApp.app"
    mkdir -p "$staged_app/Wrapper"
    ditto "$product" "$staged_app/Wrapper/SuperPooperApp.app"
    ln -s Wrapper/SuperPooperApp.app "$staged_app/WrappedBundle"
    mkdir -p "$install_dir"
    mv "$staged_app" "$wrapper"
fi
open "$wrapper"

for previous in "$installs"/*; do
    [[ -d "$previous" && "$previous" != "$install_dir" ]] || continue
    trash "$previous" >> "$log" 2>&1 || true
done
