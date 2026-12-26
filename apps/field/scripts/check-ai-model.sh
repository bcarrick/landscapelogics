#!/bin/bash
# Fails if the Gemini model in Landscape Logics' Cloud Functions (apps/web/functions/src/model.ts, the only place Field's
# AI summaries pick a model) differs from ai-model.txt (source of truth) or the README, if a stray gemini-* model
# string appears in native code, or if the apps reach the old keyed AI project or the old Armstrong data project again. Run: npm run check:ai-model
cd "$(dirname "$0")/.." || exit 1
want=$(tr -d "[:space:]" < ../../ai-model.txt)
fail=0
server=$(grep -oE "SUMMARY_MODEL = '[^']+'" ../web/functions/src/model.ts | cut -d"'" -f2)
[ "$server" = "$want" ] || { echo "Functions summary model '$server' != '$want'"; fail=1; }
stray=$(grep -rnoE 'gemini-[0-9][A-Za-z0-9._-]*' android/app/src ios/App/App 2>/dev/null)
[ -z "$stray" ] || { echo "Native code names a Gemini model; the summarizeNotes function picks it:"; echo "$stray"; fail=1; }
aiproj=armstrong-property-care-ai
old=$(grep -rln "$aiproj\|firebase-ai\|FirebaseAILogic\|FirebaseAI\b" android/app ios/App/App ios/App/App.xcodeproj ../../packages/studio/src 2>/dev/null)
[ -z "$old" ] || { echo "These files still reach the keyed AI project or the client Gemini SDK:"; echo "$old"; fail=1; }
oldproj=$(grep -rln armstrong-property-care-55f43 android/app/google-services.json ios/App/App ../mac/Sources 2>/dev/null)
[ -z "$oldproj" ] || { echo "These files still point at the old Armstrong Firebase project (use landscape-logics):"; echo "$oldproj"; fail=1; }
[ ! -e ios/App/App/Firebase/GoogleService-Info-AI.plist ] || { echo "Remove ios/App/App/Firebase/GoogleService-Info-AI.plist"; fail=1; }
grep -q "$want" README.md || { echo "README does not mention $want"; fail=1; }
[ $fail = 0 ] && echo "AI model OK: $want (served by the summarizeNotes function)"
exit $fail
