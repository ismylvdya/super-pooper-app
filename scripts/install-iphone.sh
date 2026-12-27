#!/bin/bash
# Ставит актуальное приложение на айфон по USB или Wi-Fi:
#   1. обновляет main с GitHub, проверяет и вливает ветки из очереди;
#   2. если сборка ещё под iOS 18 — переход на iOS 26 (docs/IOS26-BUILD.md), коммит и push перехода;
#   3. выбирает сопряжённый айфон, сначала по USB, затем по Wi-Fi;
#   4. пробует обновить профили подписи, при сбое собирает с сохранёнными профилями,
#      затем ставит Release поверх старой версии.
# Использование: scripts/install-iphone.sh
set -euo pipefail
cd "$(dirname "$0")/.."

BRANCH="main"
REMOTE="origin"
XCCONFIG="Config/Shared.xcconfig"
IOS18_LINE='IPHONEOS_DEPLOYMENT_TARGET[sdk=iphone*18*]'
DERIVED="./.build/DerivedData-phone"
APP="$DERIVED/Build/Products/Release-iphoneos/SuperPooperApp.app"
PROFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"

step() { echo; echo "▶ $*"; }
notify() { /usr/bin/osascript -e "display notification \"$1\" with title \"SuperPooperApp\"" >/dev/null 2>&1 || true; }
fail() { echo "✖ $*" >&2; notify "Не установлено: $*"; exit 1; }
trap 'fail "ошибка в строке $LINENO"' ERR

# 1. Update main and integrate branches queued for installation.
step "Сверяю $BRANCH с GitHub и проверяю очередь"
scripts/iphone-queue.sh integrate || fail "не удалось подготовить main к установке"

# 2. iOS 18 → iOS 26
step "Проверяю, под какую iOS сборка"
if grep -qF "$IOS18_LINE" "$XCCONFIG"; then
  XCODE_VERSION="$(xcodebuild -version)"
  XCODE_MAJOR="$(awk 'NR == 1 { split($2, v, "."); print v[1] }' <<<"$XCODE_VERSION")"
  [ "$XCODE_MAJOR" -ge 26 ] || fail "сборка под iOS 18, а для перехода на iOS 26 нужен Xcode 26 (сейчас $XCODE_MAJOR)"
  echo "Сборка под iOS 18 — перехожу на iOS 26 (docs/IOS26-BUILD.md)"
  # The switch line, and its comment block above (from the "Минимальная iOS" line to the switch).
  /usr/bin/python3 - "$XCCONFIG" "$IOS18_LINE" <<'PY'
import sys
path, marker = sys.argv[1], sys.argv[2]
lines = open(path).read().split("\n")
switch = next(i for i, l in enumerate(lines) if marker in l)
target = next(i for i in range(switch, -1, -1) if lines[i].startswith("IPHONEOS_DEPLOYMENT_TARGET ="))
start = target
while start > 0 and lines[start - 1].startswith("//"):
    start -= 1
lines[start:switch + 1] = ["// Минимальная iOS — 26.0.", lines[target]]
open(path, "w").write("\n".join(lines))
PY
  git commit --quiet -m "Build: iOS 26 minimum, the iOS 18 switch line is gone" -- "$XCCONFIG"
  git push --quiet "$REMOTE" "$BRANCH"
  echo "Переход закоммичен и запушен"
else
  echo "Уже под iOS 26"
fi

# 3. Айфон и соединение
DEVICES_JSON="$(mktemp)"
find_iphones() {
  xcrun devicectl list devices --json-output "$DEVICES_JSON" >/dev/null || return 1
  /usr/bin/python3 - "$DEVICES_JSON" "${1:-}" <<'PYTHON'
import json, sys

with open(sys.argv[1]) as device_file:
    devices = json.load(device_file)["result"]["devices"]

expected_udid = sys.argv[2]
candidates = {"wired": {}, "localNetwork": {}}
for device in devices:
    hardware = device.get("hardwareProperties", {})
    connection = device.get("connectionProperties", {})
    if hardware.get("deviceType") != "iPhone" or connection.get("pairingState") != "paired":
        continue
    transport = connection.get("transportType")
    udid = hardware.get("udid")
    if transport not in candidates or not udid or (expected_udid and udid != expected_udid):
        continue
    candidates[transport][udid] = (device["identifier"], udid, transport, device["deviceProperties"]["name"])

preferred = candidates["wired"] or candidates["localNetwork"]
for phone in preferred.values():
    print(*phone, sep="\t")
PYTHON
}

step "Ищу айфон по USB или Wi-Fi"
IPHONE="$(find_iphones)" || fail "Xcode не смог получить список устройств"
[ -n "$IPHONE" ] || fail "нет сопряжённого айфона — подключи его по USB или разблокируй и подключи к той же Wi-Fi сети, что и Mac"
[[ "$IPHONE" != *$'\n'* ]] || fail "найдено несколько айфонов с одинаковым приоритетом — подключи нужный айфон по USB и отключи остальные USB-подключения"
IFS=$'\t' read -r _ DEVICE_UDID DEVICE_TRANSPORT DEVICE_NAME <<<"$IPHONE"
if [ "$DEVICE_TRANSPORT" = wired ]; then
  echo "$DEVICE_NAME (USB)"
else
  echo "$DEVICE_NAME (Wi-Fi)"
fi

# 4. Сборка и установка
profile_backup="$(mktemp -d)"
renewed_profiles=false

restore_profiles() {
  local profile destination
  for profile in "$profile_backup"/*.mobileprovision; do
    [ -f "$profile" ] || continue
    destination="$PROFILES/${profile##*/}"
    [ -f "$destination" ] || cp -n "$profile" "$destination" || [ -f "$destination" ] || return 1
  done
}

cleanup_profiles() {
  if ! "$renewed_profiles" && ! restore_profiles; then
    echo "✖ не удалось вернуть профили. Копии сохранены в $profile_backup" >&2
    return
  fi
  trash "$profile_backup" || echo "Копии профилей сохранены в $profile_backup" >&2
}
trap cleanup_profiles EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

build_for_phone() {
  xcodebuild -project SuperPooper.xcodeproj -scheme SuperPooper -configuration Release \
    -destination "id=$DEVICE_UDID" \
    -derivedDataPath "$DERIVED" -clonedSourcePackagesDirPath ./.build/SourcePackages \
    build -quiet "$@"
}

step "Обновляю профили подписи"
BUNDLE_ID="$(awk -F' *= *' '$1 == "SP_BUNDLE_ID" { print $2 }' "$XCCONFIG")"
[ -n "$BUNDLE_ID" ] || fail "нет SP_BUNDLE_ID в $XCCONFIG"
for profile in "$PROFILES"/*.mobileprovision; do
  [ -f "$profile" ] || continue
  APP_ID="$(security cms -D -i "$profile" 2>/dev/null | plutil -extract Entitlements.application-identifier raw - 2>/dev/null || true)"
  case "${APP_ID#*.}" in
    "$BUNDLE_ID" | "$BUNDLE_ID".*) mv "$profile" "$profile_backup/" ;;
  esac
done

step "Собираю Release для $DEVICE_NAME"
if build_for_phone -allowProvisioningUpdates; then
  refreshed_build=true
else
  echo "Xcode не смог собрать с обновлением подписи. Возвращаю сохранённые профили и повторяю сборку."
  restore_profiles || fail "не удалось вернуть профили из $profile_backup"
  build_for_phone || fail "сборка с сохранёнными профилями не прошла"
  refreshed_build=false
fi
codesign --verify --deep --strict "$APP" || fail "подпись Release-сборки не прошла проверку"
MIN_OS=$(/usr/libexec/PlistBuddy -c "Print :MinimumOSVersion" "$APP/Info.plist")
EXPIRES="$(security cms -D -i "$APP/embedded.mobileprovision" | plutil -extract ExpirationDate raw -)"
renewed_profiles="$refreshed_build"
echo "Собрано, минимальная iOS $MIN_OS, подпись до $EXPIRES"

step "Ставлю на айфон"
CONNECTED_IPHONE="$(find_iphones "$DEVICE_UDID")" || fail "Xcode не смог проверить подключение перед установкой"
[ -n "$CONNECTED_IPHONE" ] || fail "$DEVICE_NAME отключился — подключи этот айфон по USB или к той же Wi-Fi сети и повтори установку"
INSTALL_DEVICE_ID="${CONNECTED_IPHONE%%$'\t'*}"
xcrun devicectl device install app --device "$INSTALL_DEVICE_ID" "$APP" >/dev/null
echo "✔ Установлено на $DEVICE_NAME ($(git log --oneline -1))"
notify "Установлено на $DEVICE_NAME"
