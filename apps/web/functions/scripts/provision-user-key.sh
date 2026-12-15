#!/bin/bash
# Gives one person on the access list their own Google Maps key (per-user keys, src/userKeys.ts). Run from
# apps/web/functions on a machine where `gcloud auth login` is done with an Owner of the project:
#   bash scripts/provision-user-key.sh <google email> "<label for the key name>" [secret label, lowercase]
#   bash scripts/provision-user-key.sh name@gmail.com "Name" name
# It creates the API key "Landscape Logics Maps key (<label>)" restricted to Map Tiles, Maps Static, Street View
# Static and Maps JavaScript; stores it in Secret Manager as user-maps-key-<first 16 hex of SHA-256(lowercase email)>
# (the name the functions look up); and lets the functions' service account read it (Secret Accessor) and replace or
# clear it from Settings (Secret Version Manager). Safe to run again: an existing key or secret is reused, and a
# secret that already has a key keeps it. The key is never printed.
set -euo pipefail
PROJECT=landscape-logics
SA_EMAIL="landscape-logics-functions@$PROJECT.iam.gserviceaccount.com"
EMAIL=$(printf '%s' "${1:?Usage: provision-user-key.sh <email> <label> [secret label]}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
LABEL="${2:?Give a label for the key name, like a first name}"
USER_LABEL="${3:-}"
if command -v sha256sum >/dev/null 2>&1; then HASH=$(printf '%s' "$EMAIL" | sha256sum); else HASH=$(printf '%s' "$EMAIL" | shasum -a 256); fi
SECRET="user-maps-key-${HASH:0:16}"
KEY_NAME="Landscape Logics Maps key ($LABEL)"
command -v gcloud >/dev/null 2>&1 || { echo "gcloud isn't installed."; exit 1; }

key_id() {
  gcloud services api-keys list --project "$PROJECT" --filter "displayName=\"$KEY_NAME\"" --format 'value(uid)' | head -1
}

echo "1/4 API key \"$KEY_NAME\""
KEY_ID=$(key_id)
if [ -z "$KEY_ID" ]; then
  # create prints the new key string, so all of its output is discarded.
  gcloud services api-keys create --project "$PROJECT" --display-name "$KEY_NAME" \
    --api-target service=tile.googleapis.com \
    --api-target service=static-maps-backend.googleapis.com \
    --api-target service=street-view-image-backend.googleapis.com \
    --api-target service=maps-backend.googleapis.com >/dev/null 2>&1
  KEY_ID=$(key_id)
fi
[ -n "$KEY_ID" ] || { echo "Couldn't create the key."; exit 1; }
echo "   key ID $KEY_ID"

echo "2/4 Secret $SECRET"
if ! gcloud secrets describe "$SECRET" --project "$PROJECT" >/dev/null 2>&1; then
  LABELS="app=landscapelogics,purpose=maps-user-key${USER_LABEL:+,user=$USER_LABEL}"
  gcloud secrets create "$SECRET" --project "$PROJECT" --replication-policy automatic --labels "$LABELS" >/dev/null
fi

echo "3/4 Storing the key (only when the secret has none yet)"
if [ -z "$(gcloud secrets versions list "$SECRET" --project "$PROJECT" --filter 'state=ENABLED' --format 'value(name)' | head -1)" ]; then
  gcloud services api-keys get-key-string "$KEY_ID" --project "$PROJECT" --format 'value(keyString)' |
    tr -d '\n' | gcloud secrets versions add "$SECRET" --project "$PROJECT" --data-file=- >/dev/null 2>&1
else
  echo "   already has a key; left as is"
fi

echo "4/4 Letting $SA_EMAIL read, replace and clear it"
for role in roles/secretmanager.secretAccessor roles/secretmanager.secretVersionManager; do
  gcloud secrets add-iam-policy-binding "$SECRET" --project "$PROJECT" \
    --member "serviceAccount:$SA_EMAIL" --role "$role" --condition None >/dev/null
done
echo "Done: $EMAIL -> secret $SECRET, key ID $KEY_ID. Restrict the key by app or referrer in the console if you can."
