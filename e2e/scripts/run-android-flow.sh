#!/usr/bin/env bash
# Runs inside the Android emulator job: installs the debug APK and runs the Field flow against the emulators
# on the host (10.0.2.2 from inside the Android emulator). On failure it prints what the screen showed and the
# app's log lines, because the job log is the easiest place to read them.
set -uo pipefail
export MAESTRO_CLI_NO_ANALYTICS=1
adb install -r apps/field/android/app/build/outputs/apk/debug/app-debug.apk || exit 1
adb logcat -c || true
adb logcat -G 16M || true
mkdir -p e2e/artifacts/maestro
"$HOME/.maestro/bin/maestro" test e2e/maestro/field-to-studio.yaml \
  --env EMULATOR_HOST=10.0.2.2 --env E2E_EMAIL="${E2E_EMAIL:-field-e2e@example.com}" --env PROJECT="${PROJECT:-E2E Garden TEST}" \
  --test-output-dir e2e/artifacts/maestro --debug-output e2e/artifacts/maestro/debug --format junit \
  --output e2e/artifacts/maestro/report.xml
status=$?
if [ "$status" -ne 0 ]; then
  echo "::group::Text on the Android screen when the flow stopped"
  adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
  adb shell cat /sdcard/ui.xml | grep -oE '(text|content-desc)="[^"]+"' | sed 's/^/  /'
  echo "::endgroup::"
  echo "::group::Field's log lines"
  pid=$(adb shell pidof app.groundwork.field | tr -d '\r')
  if [ -n "$pid" ]; then adb logcat -d --pid="$pid" | tail -200; else adb logcat -d | grep -E 'FieldTestMode|FieldCrm' | tail -100; fi
  echo "::endgroup::"
fi
adb logcat -d > e2e/artifacts/android-logcat.txt 2>/dev/null || true
exit "$status"
