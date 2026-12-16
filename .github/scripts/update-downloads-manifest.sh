#!/usr/bin/env bash
# Updates downloads-manifest.json on the rolling prerelease named by RELEASE_TAG.
#
#   update-downloads-manifest.sh ensure
#   update-downloads-manifest.sh windows|android
#
# ensure creates the prerelease when it is missing, so an upload has somewhere to go.
# windows|android records that side (version, commit, date, run id) and leaves the other
# side as it was. A short-lived tag is the lock, so a Windows publish and an Android
# publish cannot rewrite the file at the same time. The tag is not a release tag and
# matches none of the release workflows. A missing lock is an HTTP 404 whose JSON body
# gh prints on stdout; that body is not a lock.
#
# Required environment: GH_TOKEN, GITHUB_REPOSITORY, RELEASE_TAG, and for windows|android
# also VERSION, COMMIT and RUN_ID. ensure also uses COMMIT as the tag target.
#
# This script does not print download URLs. Callers should hide signed or temporary
# URLs from `gh release upload` themselves; the manifest upload below does too.

set -euo pipefail

# gh api writes the error JSON to stdout on a 404, and --jq does not filter it.
# A missing lock must look absent. Only a 40-hex object id counts as held.
sha_or_empty() {
  local body="$1"
  if [[ "$body" =~ ^[0-9a-f]{40}$ ]]; then
    printf '%s\n' "$body"
  fi
}

if [[ "${1:-}" == "--self-test" ]]; then
  missing='{"message":"Not Found","status":"404"}'
  [[ -z "$(sha_or_empty "$missing")" ]]
  [[ -z "$(sha_or_empty "")" ]]
  [[ -z "$(sha_or_empty "null")" ]]
  [[ -z "$(sha_or_empty "0123456789abcdef0123456789abcdef0123456")" ]]
  [[ "$(sha_or_empty "0123456789abcdef0123456789abcdef01234567")" == "0123456789abcdef0123456789abcdef01234567" ]]
  echo "lock sha checks passed"
  exit 0
fi

side="${1:-}"
if [[ "$side" != "ensure" && "$side" != "windows" && "$side" != "android" ]]; then
  echo "Usage: update-downloads-manifest.sh ensure|windows|android" >&2
  exit 1
fi

: "${GH_TOKEN:?}"
: "${GITHUB_REPOSITORY:?}"
: "${RELEASE_TAG:?}"
: "${COMMIT:?}"

ASSET="LandscapeLogics-Field-android.apk"
LOCK_TAG="downloads-manifest-lock"
LOCK_OWNER="${GITHUB_RUN_ID:-local}-${side}-$$"

if [[ ! "$COMMIT" =~ ^[0-9a-f]{7,40}$ ]]; then
  echo "Refusing to publish: the commit is not a SHA." >&2
  exit 1
fi

redact() {
  sed -E \
    -e 's#https://uploads\.github\.com/[^[:space:]]*#[download link hidden]#g' \
    -e 's#https://[^[:space:]]*firebaseappdistribution[^[:space:]]*#[download link hidden]#g' \
    -e 's#https://[^[:space:]]*(X-Goog-Signature|X-Goog-Algorithm|GoogleAccessId|X-Amz-Signature|X-Amz-Credential|token=)[^[:space:]]*#[download link hidden]#g'
}

ensure_release() {
  if gh release view "$RELEASE_TAG" --repo "$GITHUB_REPOSITORY" >/dev/null 2>&1; then
    return 0
  fi
  gh release create "$RELEASE_TAG" --repo "$GITHUB_REPOSITORY" \
    --prerelease \
    --latest=false \
    --target "$COMMIT" \
    --title "Landscape Logics downloads (latest main build)" \
    --notes "Newest builds from main, updated by the Publish downloads workflow." \
    >/dev/null \
    || gh release view "$RELEASE_TAG" --repo "$GITHUB_REPOSITORY" >/dev/null
}

read_lock_sha() {
  local body
  body="$(gh api "repos/$GITHUB_REPOSITORY/git/ref/tags/${LOCK_TAG}" --jq .object.sha 2>/dev/null || true)"
  sha_or_empty "$body"
}

release_lock() {
  local existing message
  existing="$(read_lock_sha)"
  [[ -n "$existing" ]] || return 0
  message="$(gh api "repos/$GITHUB_REPOSITORY/git/tags/${existing}" --jq .message 2>/dev/null || true)"
  if [[ "$message" == *" ${LOCK_OWNER}" ]]; then
    gh api --method DELETE "repos/$GITHUB_REPOSITORY/git/refs/tags/${LOCK_TAG}" >/dev/null 2>&1 || true
  fi
}

create_lock() {
  local sha tag_object now="$1"
  sha="$(gh api "repos/$GITHUB_REPOSITORY/commits/main" --jq .sha)" || return 1
  tag_object="$(
    gh api --method POST "repos/$GITHUB_REPOSITORY/git/tags" --input - --jq .sha <<EOF
{
  "tag": "$LOCK_TAG",
  "message": "lock ${now} ${LOCK_OWNER}",
  "object": "$sha",
  "type": "commit",
  "tagger": {
    "name": "github-actions[bot]",
    "email": "41898282+github-actions[bot]@users.noreply.github.com",
    "date": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  }
}
EOF
  )" || return 1
  gh api --method POST "repos/$GITHUB_REPOSITORY/git/refs" \
    -f ref="refs/tags/${LOCK_TAG}" \
    -f sha="$tag_object" >/dev/null
}

acquire_lock() {
  local now existing message lock_time
  for _ in $(seq 1 40); do
    now="$(date -u +%s)"
    existing="$(read_lock_sha)"
    if [[ -z "$existing" ]]; then
      if create_lock "$now"; then
        return 0
      fi
      # Another publish created it first.
      continue
    fi
    message="$(gh api "repos/$GITHUB_REPOSITORY/git/tags/${existing}" --jq .message 2>/dev/null || true)"
    lock_time="${message#lock }"
    lock_time="${lock_time%% *}"
    # A cancelled job can leave the lock behind. A live update finishes in seconds.
    if [[ "$lock_time" =~ ^[0-9]+$ ]] && (( now - lock_time > 90 )); then
      gh api --method DELETE "repos/$GITHUB_REPOSITORY/git/refs/tags/${LOCK_TAG}" >/dev/null 2>&1 || true
      continue
    fi
    sleep 3
  done
  echo "Timed out waiting to update the downloads manifest." >&2
  return 1
}

write_notes() {
  local manifest="$1"
  local win_version win_commit win_run android_version android_commit android_run notes
  win_version="$(jq -r '.version // empty' "$manifest")"
  win_commit="$(jq -r '.commit // empty' "$manifest")"
  win_run="$(jq -r '.runId // empty' "$manifest")"
  android_version="$(jq -r '.android.version // empty' "$manifest")"
  android_commit="$(jq -r '.android.commit // empty' "$manifest")"
  android_run="$(jq -r '.android.runId // empty' "$manifest")"
  notes="Newest builds from main, updated by the Publish downloads workflow."
  if [[ -n "$win_version" ]]; then
    notes+=$'\n\n'"Windows ${win_version} from ${win_commit:0:7} (Release · Windows run ${win_run}). The installers are unsigned betas. Fixed names: LandscapeLogics-Setup-x64.exe, LandscapeLogics-Setup-arm64.exe, and the portable zips."
  fi
  if [[ -n "$android_version" ]]; then
    notes+=$'\n\n'"Android Field ${android_version} from ${android_commit:0:7} (Publish downloads run ${android_run}). Fixed name: ${ASSET}. Debug-signed until the upload-signing secrets are set. The app requires a sign-in."
  fi
  gh release edit "$RELEASE_TAG" --repo "$GITHUB_REPOSITORY" --prerelease --notes "$notes" >/dev/null
}

if [[ "$side" == "ensure" ]]; then
  ensure_release
  exit 0
fi

: "${VERSION:?}"
: "${RUN_ID:?}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?$ ]]; then
  echo "Refusing to publish: the version is not MAJOR.MINOR.PATCH." >&2
  exit 1
fi
if [[ ! "$RUN_ID" =~ ^[0-9]+$ ]] || (( RUN_ID < 1 )); then
  echo "Refusing to publish: the run id is not a number." >&2
  exit 1
fi

trap release_lock EXIT
acquire_lock
ensure_release

current="${RUNNER_TEMP:-/tmp}/downloads-manifest-current.json"
merged="${RUNNER_TEMP:-/tmp}/downloads-manifest.json"
verify="${RUNNER_TEMP:-/tmp}/downloads-manifest-verify.json"
if ! gh release download "$RELEASE_TAG" --repo "$GITHUB_REPOSITORY" -p downloads-manifest.json -O "$current" 2>/dev/null; then
  echo '{}' > "$current"
fi
jq -e 'type == "object"' "$current" >/dev/null

before_windows="$(jq -r '.runId // 0' "$current")"
before_android="$(jq -r '.android.runId // 0' "$current")"
if [[ "$side" == "windows" && "$RUN_ID" -le "$before_windows" ]]; then
  echo "Manifest already records Windows run $before_windows."
  exit 0
fi
if [[ "$side" == "android" && "$RUN_ID" -le "$before_android" ]]; then
  echo "Manifest already records Android run $before_android."
  exit 0
fi

now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
jq -n \
  --slurpfile current "$current" \
  --arg side "$side" \
  --arg version "$VERSION" \
  --arg commit "$COMMIT" \
  --arg date "$now" \
  --argjson runId "$RUN_ID" \
  --arg asset "$ASSET" \
  '
  ($current[0] // {}) as $cur
  | (if $side == "windows" and ($runId > ($cur.runId // 0)) then
      {version: $version, commit: $commit, date: $date, runId: $runId}
    else
      {version: $cur.version, commit: $cur.commit, date: $cur.date, runId: $cur.runId}
    end) as $win
  | (if $side == "android" and ($runId > ($cur.android.runId // 0)) then
      {version: $version, commit: $commit, date: $date, runId: $runId, asset: $asset}
    else
      $cur.android
    end) as $android
  | $win + (if $android == null then {} else {android: $android} end)
  | with_entries(select(.value != null))
  ' > "$merged"

gh release upload "$RELEASE_TAG" --repo "$GITHUB_REPOSITORY" --clobber "$merged" 2>&1 | redact
downloaded=false
for _ in 1 2 3 4 5; do
  if gh release download "$RELEASE_TAG" --repo "$GITHUB_REPOSITORY" -p downloads-manifest.json -O "$verify" 2>/dev/null; then
    downloaded=true
    break
  fi
  sleep 2
done
if [[ "$downloaded" != true ]]; then
  echo "The manifest upload could not be read back." >&2
  exit 1
fi
got_windows="$(jq -r '.runId // 0' "$verify")"
got_android="$(jq -r '.android.runId // 0' "$verify")"
want_windows="$before_windows"
want_android="$before_android"
if [[ "$side" == "windows" ]]; then want_windows="$RUN_ID"; fi
if [[ "$side" == "android" ]]; then want_android="$RUN_ID"; fi
if (( got_windows < want_windows || got_android < want_android )); then
  echo "The manifest update did not stick. Another publish may have replaced it." >&2
  exit 1
fi
write_notes "$verify"
if [[ "$side" == "windows" ]]; then
  echo "Recorded Windows $VERSION (run $RUN_ID) in the downloads manifest."
else
  echo "Recorded Android $VERSION (run $RUN_ID) in the downloads manifest."
fi
