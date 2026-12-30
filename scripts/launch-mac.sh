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
    icon="AppResources/Assets.xcassets/AppIcon.appiconset/AppIcon-light.png"
    iconset="$staging/SuperPooper.iconset"
    mkdir "$iconset"
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" "$icon" --out "$iconset/icon_${size}x${size}.png" >/dev/null
        sips -z "$((2 * size))" "$((2 * size))" "$icon" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$iconset" -o "$app/Contents/Resources/SuperPooperApp.icns"
    info="$app/Contents/Info.plist"
    plutil -replace CFBundleIdentifier -string local.superpooperapp.launcher "$info"
    plutil -replace CFBundleIconFile -string SuperPooperApp.icns "$info"
    # osacompile can also install a stock asset-catalog icon with precedence over CFBundleIconFile.
    if plutil -extract CFBundleIconName raw "$info" >/dev/null 2>&1; then
        plutil -remove CFBundleIconName "$info"
    fi
    codesign --force --sign - "$app"
    # Publish a fresh bundle so IconServices doesn't reuse osacompile's cached icon.
    published="$staging/publish/SuperPooperApp.app"
    ditto "$app" "$published"
    mv "$published" "$launcher"
    echo "Installed $launcher"
    exit 0
fi

support="$HOME/Library/Application Support/SuperPooper/Mac Launcher"
installs="$support/Builds"
derived="$PWD/.build/DerivedData-mac"
log="$support/launch.log"
receipt="$derived/launch-receipt"
mkdir -p "$installs"

hash_sources() (
    cd "$1"
    shift
    git ls-files -z --cached --others --exclude-standard -- "$@" |
        while IFS= read -r -d '' file; do
            if [[ -f "$file" ]]; then printf '%s\0' "$file"; fi
        done |
        xargs -0 shasum -a 256
)

build_fingerprint() (
    developer="${DEVELOPER_DIR:-$(xcode-select -p)}"
    if [[ "$developer" == *.app ]]; then developer="$developer/Contents/Developer"; fi
    printf 'mac-launch-v1\n%s\n' "$developer"
    shasum -a 256 "$developer/../version.plist" || exit 1
    hash_sources . App AppResources Config Core Data Debug DesignSystem Domain Features Resources SuperPooper.xcodeproj Widgets || exit 1
    if [[ -f Config/Local.xcconfig ]]; then shasum -a 256 Config/Local.xcconfig || exit 1; fi
    hash_sources ../list-lab ListEngineChumbulev/Package.swift ListEngineChumbulev/Sources \
        MenuEngineChumbulev/Package.swift MenuEngineChumbulev/Sources
)

provisioning_expiry() {
    local bundle profile_date profile_expiry earliest=0
    for bundle in "$1" "$1"/PlugIns/*.appex; do
        [[ -d "$bundle" ]] || continue
        profile_date="$(security cms -D -i "$bundle/embedded.mobileprovision" 2>/dev/null |
            plutil -extract ExpirationDate raw -)" || return 1
        profile_expiry="$(date -uj -f '%Y-%m-%dT%H:%M:%SZ' "$profile_date" '+%s')" || return 1
        if (( earliest == 0 || profile_expiry < earliest )); then earliest="$profile_expiry"; fi
    done
    printf '%s\n' "$earliest"
}

fingerprint="$(build_fingerprint | shasum -a 256 | awk '{print $1}')"
if [[ -f "$receipt" ]] && read -r cached_fingerprint cached_build expires < "$receipt" &&
    [[ "$fingerprint" == "$cached_fingerprint" && "$cached_build" =~ ^[0-9a-f]{64}$ && "$expires" =~ ^[0-9]{1,12}$ ]] &&
    (( expires > $(date '+%s') )); then
    cached_app="$installs/$cached_build/SuperPooperApp.app"
    if [[ -x "$cached_app/WrappedBundle/SuperPooperApp" ]] && open "$cached_app"; then
        exit 0
    fi
    if [[ -d "$cached_app" ]]; then trash "$cached_app"; fi
fi

if ! xcodebuild -project SuperPooper.xcodeproj -scheme SuperPooper -configuration Release \
    -destination 'platform=macOS,variant=iOS' \
    -derivedDataPath "$derived" -clonedSourcePackagesDirPath .build/SourcePackages \
    -allowProvisioningUpdates build > "$log" 2>&1; then
    echo "Xcode could not build SuperPooperApp. Build log: $log" >&2
    exit 1
fi

product="$derived/Build/Products/Release-iphoneos/SuperPooperApp.app"
code_hash="$(codesign -dv --verbose=4 "$product" 2>&1 | awk -F= '$1 == "CDHash" {print $2}')"
if [[ -z "$code_hash" ]]; then
    echo "The SuperPooperApp build has no code signature. Build log: $log" >&2
    exit 1
fi
build_id="$({
    cd "$product"
    printf '%s\n' "$code_hash"
    shasum -a 256 embedded.mobileprovision PlugIns/*.appex/embedded.mobileprovision
} | shasum -a 256 | awk '{print $1}')"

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

expires="$(provisioning_expiry "$product" 2>> "$log" || printf '0')"
if fresh_fingerprint="$(build_fingerprint | shasum -a 256 | awk '{print $1}')" &&
    [[ "$fingerprint" == "$fresh_fingerprint" ]]; then
    new_receipt="$(mktemp "$derived/.launch-receipt.XXXXXX")"
    printf '%s %s %s\n' "$fingerprint" "$build_id" "$expires" > "$new_receipt"
    mv -f "$new_receipt" "$receipt"
fi

for previous in "$installs"/*; do
    [[ -d "$previous" && "$previous" != "$install_dir" ]] || continue
    trash "$previous" >> "$log" 2>&1 || true
done
