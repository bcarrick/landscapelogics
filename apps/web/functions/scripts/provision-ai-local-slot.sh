#!/bin/bash
# Gives one person on the access list a slot for their own local AI endpoint (Settings → AI Routing, src/aiLocalConfig.ts).
# Run from apps/web/functions on a machine where `gcloud auth login` is done with an Owner of the project:
#   bash scripts/provision-ai-local-slot.sh <google email> [secret label, lowercase]
# It creates the empty Secret Manager secret user-ai-local-<first 16 hex of SHA-256(lowercase email)> (the name the
# functions look up) and lets the functions' service account read it (Secret Accessor) and replace or clear it from
# Settings (Secret Version Manager). The person then saves their endpoint's address and key in the app; nothing is
# stored here. Safe to run again.
set -euo pipefail
PROJECT=landscape-logics
SA_EMAIL="landscape-logics-functions@$PROJECT.iam.gserviceaccount.com"
EMAIL=$(printf '%s' "${1:?Usage: provision-ai-local-slot.sh <email> [secret label]}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
USER_LABEL="${2:-}"
if command -v sha256sum >/dev/null 2>&1; then HASH=$(printf '%s' "$EMAIL" | sha256sum); else HASH=$(printf '%s' "$EMAIL" | shasum -a 256); fi
SECRET="user-ai-local-${HASH:0:16}"
command -v gcloud >/dev/null 2>&1 || { echo "gcloud isn't installed."; exit 1; }

echo "1/2 Secret $SECRET"
if ! gcloud secrets describe "$SECRET" --project "$PROJECT" >/dev/null 2>&1; then
  LABELS="app=landscapelogics,purpose=ai-local-endpoint${USER_LABEL:+,user=$USER_LABEL}"
  gcloud secrets create "$SECRET" --project "$PROJECT" --replication-policy automatic --labels "$LABELS" >/dev/null
fi

echo "2/2 Letting $SA_EMAIL read, replace and clear it"
for role in roles/secretmanager.secretAccessor roles/secretmanager.secretVersionManager; do
  gcloud secrets add-iam-policy-binding "$SECRET" --project "$PROJECT" \
    --member "serviceAccount:$SA_EMAIL" --role "$role" --condition None >/dev/null
done
echo "Done: $EMAIL -> secret $SECRET. They can now save a local AI endpoint in Settings → AI Routing."
