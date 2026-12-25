#!/bin/bash
# One-time setup and deploy for Landscape Logics' Cloud Functions in the data project. Run from apps/web/functions on a
# machine where `gcloud auth login` and `firebase login` are done with an Owner of the project:
#   bash scripts/setup.sh
# Safe to run again. The capture and browser keys stay restricted to their separate API sets; the browser key is
# also restricted to Studio's hosting origins, localhost and packaged Windows origins. App Check stays in monitoring mode
# (ENFORCE_APP_CHECK=false). Neither key is ever printed.
set -euo pipefail
PROJECT=landscape-logics
SA=landscape-logics-functions
SA_EMAIL="$SA@$PROJECT.iam.gserviceaccount.com"
CAPTURE_KEY_NAME="Landscape Logics capture (handed out by mapsKey)"
BROWSER_KEY_NAME="Landscape Logics browser (Maps JavaScript)"
BROWSER_REFERRERS="https://landscape-logics.web.app/*,https://app.landscapelogics.com/*,http://localhost:*/*,http://127.0.0.1:*/*,http://tauri.localhost/*,https://tauri.localhost/*"
cd "$(dirname "$0")/.."
# Use an installed Firebase CLI, or run it through npx (no global install needed).
if command -v firebase >/dev/null 2>&1; then FIREBASE=(firebase); else FIREBASE=(npx -y firebase-tools@latest); fi
command -v gcloud >/dev/null 2>&1 || { echo "gcloud isn't installed. Install it with: curl https://sdk.cloud.google.com | bash"; exit 1; }

echo "1/7 Turning on the APIs the functions use"
gcloud services enable --project "$PROJECT" \
  aiplatform.googleapis.com secretmanager.googleapis.com cloudfunctions.googleapis.com run.googleapis.com \
  cloudbuild.googleapis.com artifactregistry.googleapis.com eventarc.googleapis.com apikeys.googleapis.com \
  maps-backend.googleapis.com tile.googleapis.com static-maps-backend.googleapis.com street-view-image-backend.googleapis.com

echo "2/7 Service account $SA_EMAIL"
gcloud iam service-accounts describe "$SA_EMAIL" --project "$PROJECT" >/dev/null 2>&1 ||
  gcloud iam service-accounts create "$SA" --project "$PROJECT" --display-name "Landscape Logics Cloud Functions"
# roles/firebaseauth.viewer lets feedbackEmail read the link owner's verified email (getAuth().getUser); without it the email is skipped.
for role in roles/aiplatform.user roles/datastore.user roles/firebaseappcheck.tokenVerifier roles/secretmanager.secretAccessor roles/firebaseauth.viewer; do
  gcloud projects add-iam-policy-binding "$PROJECT" --member "serviceAccount:$SA_EMAIL" --role "$role" \
    --condition None --quiet >/dev/null
done
# Website leads (leadIntake, leadRead) save and read lead photos under users/{uid}/leads/ in the Storage bucket only.
gcloud storage buckets add-iam-policy-binding "gs://$PROJECT.firebasestorage.app" \
  --member "serviceAccount:$SA_EMAIL" --role roles/storage.objectAdmin --quiet >/dev/null
# Firestore triggers (leadRead, leadDraft, feedbackEmail) run through Eventarc as this account. Without these two roles
# Eventarc's push to the function is refused (HTTP 403) and the trigger never runs.
for role in roles/run.invoker roles/eventarc.eventReceiver; do
  gcloud projects add-iam-policy-binding "$PROJECT" --member "serviceAccount:$SA_EMAIL" --role "$role" \
    --condition None --quiet >/dev/null
done

echo "3/7 Capture key limited to Map Tiles, Maps Static and Street View Static"
CAPTURE_KEY_ID=$(gcloud services api-keys list --project "$PROJECT" --filter "displayName=\"$CAPTURE_KEY_NAME\"" --format 'value(uid)' | head -1)
if [ -z "$CAPTURE_KEY_ID" ]; then
  gcloud services api-keys create --project "$PROJECT" --display-name "$CAPTURE_KEY_NAME" \
    --api-target service=tile.googleapis.com \
    --api-target service=static-maps-backend.googleapis.com \
    --api-target service=street-view-image-backend.googleapis.com >/dev/null
  CAPTURE_KEY_ID=$(gcloud services api-keys list --project "$PROJECT" --filter "displayName=\"$CAPTURE_KEY_NAME\"" --format 'value(uid)' | head -1)
else
  gcloud services api-keys update "$CAPTURE_KEY_ID" --project "$PROJECT" \
    --api-target service=tile.googleapis.com \
    --api-target service=static-maps-backend.googleapis.com \
    --api-target service=street-view-image-backend.googleapis.com >/dev/null
fi

echo "4/7 Browser key limited to Maps JavaScript and Studio referrers"
BROWSER_KEY_ID=$(gcloud services api-keys list --project "$PROJECT" --filter "displayName=\"$BROWSER_KEY_NAME\"" --format 'value(uid)' | head -1)
if [ -z "$BROWSER_KEY_ID" ]; then
  gcloud services api-keys create --project "$PROJECT" --display-name "$BROWSER_KEY_NAME" \
    --api-target service=maps-backend.googleapis.com \
    --allowed-referrers "$BROWSER_REFERRERS" >/dev/null
  BROWSER_KEY_ID=$(gcloud services api-keys list --project "$PROJECT" --filter "displayName=\"$BROWSER_KEY_NAME\"" --format 'value(uid)' | head -1)
else
  gcloud services api-keys update "$BROWSER_KEY_ID" --project "$PROJECT" \
    --api-target service=maps-backend.googleapis.com \
    --allowed-referrers "$BROWSER_REFERRERS" >/dev/null
fi

echo "5/7 Storing the capture-only MAPS_API_KEY secret"
gcloud services api-keys get-key-string "$CAPTURE_KEY_ID" --project "$PROJECT" --format 'value(keyString)' |
  tr -d '\n' | "${FIREBASE[@]}" functions:secrets:set MAPS_API_KEY --project "$PROJECT" --data-file=- --force

echo "6/7 Storing the browser-only MAPS_BROWSER_API_KEY secret"
gcloud services api-keys get-key-string "$BROWSER_KEY_ID" --project "$PROJECT" --format 'value(keyString)' |
  tr -d '\n' | "${FIREBASE[@]}" functions:secrets:set MAPS_BROWSER_API_KEY --project "$PROJECT" --data-file=- --force

echo "7/7 Deploying the functions and Firestore rules (App Check in monitoring mode)"
cd ..
"${FIREBASE[@]}" deploy --only functions,firestore:rules --project "$PROJECT"
echo "Done. Set daily quota caps for all Maps APIs in Google Cloud console > APIs & Services > Quotas."
