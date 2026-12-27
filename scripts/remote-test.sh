#!/bin/bash
# Runs DiaTweaks build + verification on the dedicated bare-metal macOS CI host (mbp-ci)
# under /usr/local/bin/ci-lock, so Dia and build/ on your dev Mac are never disturbed.
#
# Usage:
#   scripts/remote-test.sh          # build & test ~/Applications/Dia.app on mbp-ci
#   scripts/remote-test.sh --check  # also run 'make check' unit/ASan suite on mbp-ci
#
# Environment:
#   DIATWEAKS_CI_HOST   SSH host alias (default: mbp-ci)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
CI_HOST="${DIATWEAKS_CI_HOST:-mbp-ci}"
RUN_CHECK=0

for arg in "$@"; do
  case "$arg" in
    --check) RUN_CHECK=1 ;;
    -h|--help)
      sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

cd "$PROJECT_DIR"
BRANCH="$(git symbolic-ref --short HEAD 2>/dev/null || git rev-parse --abbrev-ref HEAD 2>/dev/null || echo main)"
BRANCH="$(printf '%s\n' "$BRANCH" | head -n 1)"
SLUG="$(printf '%s' "$BRANCH" | tr -cs 'A-Za-z0-9._-' '-')"
REMOTE_SRC="ci-work/diatweaks/src-$SLUG"

echo "Syncing DiaTweaks ($BRANCH) to $CI_HOST:~/$REMOTE_SRC..."
# make builds every source file it finds, so one moved or deleted since the last sync would still be linked in.
ssh -o BatchMode=yes "$CI_HOST" "mkdir -p ~/$REMOTE_SRC && find ~/$REMOTE_SRC -mindepth 1 -maxdepth 1 ! -name build -exec rm -rf {} +"
git ls-files -z --cached --others --exclude-standard \
  | rsync -az --from0 --files-from=- ./ "$CI_HOST:~/$REMOTE_SRC/"

BUILD_CMD="cd ~/$REMOTE_SRC && make -j\$(sysctl -n hw.ncpu) build/diapatch build/DiaPatches.dylib"
if [[ "$RUN_CHECK" == 1 ]]; then
  BUILD_CMD="$BUILD_CMD && make -j\$(sysctl -n hw.ncpu) check"
fi
echo "Building DiaTweaks on $CI_HOST (build lock)..."
ssh -o BatchMode=yes "$CI_HOST" \
  "ci-lock run build --label $(printf %q "diatweaks build ($BRANCH)") -- bash -lc $(printf %q "$BUILD_CMD")"

mkdir -p build
rm -f build/test-report.json

echo "Running DiaTweaks GUI test on $CI_HOST (desktop lock)..."
status=0
set +e
ssh -o BatchMode=yes "$CI_HOST" \
  "ci-lock run desktop --label $(printf %q "diatweaks gui test ($BRANCH)") -- bash -s" \
  "$REMOTE_SRC" <<'REMOTE_EOF'
set -euo pipefail
src="$HOME/$1"

me="$(id -un)"
console_user="$(stat -f %Su /dev/console)"
if [[ "$console_user" != "$me" ]]; then
  echo "ERROR: $me must be the logged-in Aqua console user (currently '$console_user')." >&2
  exit 1
fi
if swift -e 'import CoreGraphics; import Foundation; let d = CGSessionCopyCurrentDictionary() as? [String:Any]; exit((d?["CGSSessionScreenIsLocked"] as? Bool == true || d?["CGSSessionScreenIsLocked"] as? Int == 1) ? 0 : 1)'; then
  echo "ERROR: Screen on $HOSTNAME is locked; unlock '$me' and retry." >&2
  exit 2
fi

work="$HOME/ci-work/diatweaks"
support="$work/support"
cache="$work/cache"
app="$HOME/Applications/Dia.app"
report="$work/test-report.json"

mkdir -p "$HOME/Applications" "$support/bin" "$cache"

# Test an isolated user-owned copy of Dia so patching & signing never require sudo or mutate /Applications/Dia.app.
# /Applications/Dia.app belongs to an admin account and can lag behind the copy, so it only replaces an older one.
build_of() { /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$1/Contents/Info.plist" 2>/dev/null || echo 0; }
pristine="$support/pristine/Dia.app"
newest="$pristine"
if (( $(build_of /Applications/Dia.app) > $(build_of "$pristine") )); then newest=/Applications/Dia.app; fi
if [[ ! -d "$newest" ]]; then
  echo "ERROR: /Applications/Dia.app is not installed on $HOSTNAME." >&2
  exit 1
fi
need_install=0
if [[ ! -x "$app/Contents/MacOS/Dia" || "$newest" != "$pristine" ]]; then
  echo "Copying $newest ($(build_of "$newest")) -> $app..."
  rm -rf "$app"
  ditto "$newest" "$app"
  xattr -cr "$app" 2>/dev/null || true
  need_install=1
fi

dia="$app/Contents/MacOS/Dia"
cleanup() {
  pkill -u "$(id -u)" -f "$dia" 2>/dev/null || true
}
trap cleanup EXIT

cleanup
sleep 1
plutil -replace launching -bool NO "$support/safe-mode.plist" 2>/dev/null || true

cp -f "$src/build/diapatch" "$support/bin/diapatch"
cp "$src/build/DiaPatches.dylib" "$support/.DiaPatches.dylib.$$"
mv -f "$support/.DiaPatches.dylib.$$" "$support/DiaPatches.dylib"

export DIAPATCH_APP="$app"
export DIAPATCH_HOME="$support"
export DIAPATCH_CACHE="$cache"
# Sign with the stable "DiaPatches Local Signing" identity, as on the dev Mac: the Dia Safe Storage ACL trusts its
# designated requirement across rebuilds, while an ad-hoc signature changes cdhash and locks Dia out of its profile.
# SSH sessions see the login keychain locked, so unlock it for diapatch and the test Dia.
security unlock-keychain -p "$(cat "$support/keychain-password")" login.keychain-db
[[ "$(cat "$support/identity" 2>/dev/null)" == "-" ]] && rm -f "$support/identity"
export DIAPATCH_NO_AGENT=1
export DIAPATCH_NO_RELAUNCH=1
export DIAPATCH_KEYCHAIN_PASSWORD_FILE="$support/keychain-password"

if [[ "$need_install" == 1 ]]; then
  "$support/bin/diapatch" install >/dev/null
else
  "$support/bin/diapatch" build >/dev/null
  "$support/bin/diapatch" apply | grep -E "Dia Safe Storage" || true
fi

# Keep iCloud Passwords Signed In copies Apple's extension from a Dia profile, and the test Dia looks for one in $support.
apple=pejdijmoenmkgeppbflobdenhhabjlaj
extension="$support/Dia/User Data/Default/Extensions/$apple"
if ! ls "$extension"/*/manifest.json >/dev/null 2>&1; then
  crx="$(mktemp -d)"
  curl -fsSL -m 60 -o "$crx/apple.crx" "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=143.0.0.0&acceptformat=crx3&x=id%3D$apple%26uc" || true
  # unzip warns about the signature in front of a .crx's archive and exits with 1.
  unzip -qo "$crx/apple.crx" -d "$crx/unpacked" 2>/dev/null || true
  if version="$(plutil -extract version raw "$crx/unpacked/manifest.json" 2>/dev/null)"; then
    mkdir -p "$extension"
    mv "$crx/unpacked" "$extension/${version}_0"
  else
    echo "Couldn't download Apple's iCloud Passwords extension, so its tweak will report it missing." >&2
  fi
  rm -rf "$crx"
fi

rm -f "$report"
DIAPATCH_TEST="$report" nohup "$dia" >/dev/null 2>&1 &
test_pid=$!
for _ in $(seq 600); do
  [[ -f "$report" ]] && break
  kill -0 "$test_pid" 2>/dev/null || break
  sleep 0.5
done
if [[ ! -f "$report" ]]; then
  echo "Dia on $HOSTNAME wrote no report in 5 minutes, or quit before writing one." >&2
  exit 1
fi
REMOTE_EOF
status=$?
set -e

rsync -az "$CI_HOST:~/ci-work/diatweaks/test-report.json" build/test-report.json 2>/dev/null || true
if [[ "$status" != 0 || ! -f build/test-report.json ]]; then
  exit "${status:-1}"
fi

exec python3 - build/test-report.json <<'PYEOF'
import json, sys
report = json.load(open(sys.argv[1]))
tabs = "in the sidebar" if report["layout"] == "vertical" else "at the top"
print(f"Dia {report['dia']}, tabs {tabs}. The test can't move them: switch in Dia and run it again for the other layout.")
problems = 0
for key in report["unavailable"]:
    print(f"FAIL {key} is unavailable on this Dia version")
    problems += 1
if report["safeMode"]:
    print("FAIL Dia is in safe mode, so no patches loaded")
    problems += 1
for scenario in report["scenarios"]:
    print(("FAIL " if scenario["failures"] else "ok   ") + scenario["name"])
    for key, problem in sorted(scenario["failures"].items()):
        print(f"     {key}: {problem}")
    problems += len(scenario["failures"])
print(f"{len(report['scenarios'])} scenarios, {problems} problems")
sys.exit(1 if problems else 0)
PYEOF
