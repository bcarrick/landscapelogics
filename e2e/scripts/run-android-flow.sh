#!/usr/bin/env bash
# Runs inside the Android emulator job: installs the debug APK and runs the Field flow against the emulators
# on the host (10.0.2.2 from inside the Android emulator).
set -euo pipefail
adb install -r apps/field/android/app/build/outputs/apk/debug/app-debug.apk
mkdir -p e2e/artifacts/maestro
"$HOME/.maestro/bin/maestro" test e2e/maestro/field-to-studio.yaml \
  --env EMULATOR_HOST=10.0.2.2 --env E2E_EMAIL="${E2E_EMAIL:-field-e2e@example.com}" --env PROJECT="${PROJECT:-E2E Garden TEST}" \
  --test-output-dir e2e/artifacts/maestro --debug-output e2e/artifacts/maestro/debug --format junit \
  --output e2e/artifacts/maestro/report.xml
