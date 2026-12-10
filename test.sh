#!/bin/sh
set -eu
cd "$(dirname "$0")"
if [ -n "${DIATWEAKS_CI_HOST:-}" ] && [ -x "./scripts/remote-test.sh" ]; then
    exec bash ./scripts/remote-test.sh
fi
support="${DIAPATCH_HOME:-$HOME/Library/Application Support/DiaPatches}"
app=${DIAPATCH_APP:-}
if [ -z "$app" ]; then
    app=/Applications/Dia.app
    for candidate in "$(cat "$support/dia-app" 2>/dev/null)" /Applications/Dia.app "$HOME/Applications/Dia.app"; do
        if [ -x "$candidate/Contents/MacOS/Dia" ]; then app=$candidate; break; fi
    done
fi
dia="$app/Contents/MacOS/Dia"
report="$PWD/build/test-report.json"

pid=$(pgrep -f "$dia\$" || true)
[ -z "$pid" ] || kill -TERM $pid
while [ -n "$pid" ] && kill -0 $pid 2>/dev/null; do sleep 0.5; done
# Dia skips its quit notification on SIGTERM, so safe mode would count this as a crash at launch.
plutil -replace launching -bool NO "$support/safe-mode.plist" 2>/dev/null || true
# Dia only loads the dylib it was signed with, and the dylib only runs the diapatch built with it, so both go in and Dia
# is signed again. macOS asks about "Dia Safe Storage" once for each new build.
cp -f build/diapatch "$support/bin/diapatch"
# Replace the file rather than overwrite it, so a Dia that has the old one mapped never sees its pages change.
cp build/DiaPatches.dylib "$support/.DiaPatches.dylib.$$" && mv -f "$support/.DiaPatches.dylib.$$" "$support/DiaPatches.dylib"
"$support/bin/diapatch" build >/dev/null
"$support/bin/diapatch" apply >/dev/null
rm -f "$report"
DIAPATCH_TEST="$report" nohup "$dia" >/dev/null 2>&1 &
test_pid=$!
for _ in $(seq 600); do [ -f "$report" ] && break; kill -0 $test_pid 2>/dev/null || break; sleep 0.5; done
[ -f "$report" ] || { echo "Dia wrote no report in 5 minutes, or quit before writing one. Is it patched (./install.sh), and was every other Dia closed?" >&2; exit 1; }

exec python3 - "$report" <<'EOF'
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
EOF
