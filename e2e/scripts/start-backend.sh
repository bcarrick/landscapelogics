#!/usr/bin/env bash
# Starts the Firebase emulators (real security rules) and Studio's dev server in emulator mode, waits for both,
# and gives the test account Studio access. Run from the repository root. Logs go to e2e/artifacts/.
set -euo pipefail
mkdir -p e2e/artifacts
(cd apps/web && nohup ../../node_modules/.bin/firebase emulators:start --project landscape-logics \
  --config firebase.e2e.json > ../../e2e/artifacts/emulators.log 2>&1 &)
VITE_FIREBASE_EMULATORS=127.0.0.1 VITE_E2E_EMAIL="${E2E_EMAIL:-field-e2e@example.com}" \
  nohup npm run dev -w @landscapelogics/web -- --host 127.0.0.1 > e2e/artifacts/studio-dev.log 2>&1 &

for i in $(seq 1 90); do
  if grep -q 'All emulators ready' e2e/artifacts/emulators.log && curl -sf http://127.0.0.1:5178/ > /dev/null; then
    node e2e/scripts/emulator-data.mjs seed
    exit 0
  fi
  sleep 2
done
echo "Emulators or Studio didn't start" >&2
tail -40 e2e/artifacts/emulators.log e2e/artifacts/studio-dev.log >&2
exit 1
