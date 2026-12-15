#!/bin/bash
# Xcode build phase of the iPhone app (runs before Copy Bundle Resources): makes sure the app bundles Field's engine
# page, ios/App/App/Google3D/google3d.html. Cloud sync, visit export and the Google 3D views all run in that page, so
# a build without it can't sync. The page is generated and not committed (npm run build:native or build:google3d
# makes it). This phase builds it when it is missing or older than its sources, and stops the build if it can't.
set -eo pipefail

field="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$field/../.." && pwd)"
page="$field/ios/App/App/Google3D/google3d.html"
fix="In apps/field run: npm run build:native (run npm ci at the repo root first if you haven't)."

# The page is out of date when it is missing or empty, or any of its sources changed after it was built.
stale() {
  [ -s "$page" ] || return 0
  [ -n "$(find "$field/google3d.html" "$field/src" "$repo/packages/studio/src" "$repo/apps/web/platform.ts" \
    -type f -newer "$page" -print 2>/dev/null | head -n 1)" ]
}

stale || exit 0

# Xcode runs build phases with a short PATH, so look where Node is usually installed.
command -v npm >/dev/null 2>&1 || export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.volta/bin:$PATH"
if ! command -v npm >/dev/null 2>&1 && [ -s "${NVM_DIR:-$HOME/.nvm}/nvm.sh" ]; then
  # shellcheck disable=SC1091
  . "${NVM_DIR:-$HOME/.nvm}/nvm.sh" >/dev/null 2>&1 || true
fi

if command -v npm >/dev/null 2>&1 && [ -d "$repo/node_modules" ]; then
  echo "Building Field's engine page (npm run build:google3d)..."
  if ! (cd "$field" && npm run build:google3d); then
    echo "error: Field's engine page (Google3D/google3d.html) didn't build. $fix" >&2
    exit 1
  fi
elif [ -s "$page" ]; then
  echo "warning: Field's engine page (Google3D/google3d.html) is older than its sources and Node isn't available to rebuild it. $fix"
  exit 0
fi

if [ ! -s "$page" ]; then
  echo "error: This build has no engine page (Google3D/google3d.html), so cloud sync and visit export wouldn't work. $fix" >&2
  exit 1
fi
