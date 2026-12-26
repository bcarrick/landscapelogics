#!/bin/bash
# Builds the .blend file from this Landscape Logics export. Double-click to run.
cd "$(dirname "$0")" || exit 1
BLENDER=""
for c in "/Applications/Blender.app/Contents/MacOS/Blender" "$HOME/Applications/Blender.app/Contents/MacOS/Blender"; do
  if [ -x "$c" ]; then BLENDER="$c"; break; fi
done
if [ -z "$BLENDER" ]; then
  found=$(ls -d /Applications/Blender*.app "$HOME"/Applications/Blender*.app 2>/dev/null | sort -V | tail -1)
  if [ -n "$found" ] && [ -x "$found/Contents/MacOS/Blender" ]; then BLENDER="$found/Contents/MacOS/Blender"; fi
fi
if [ -z "$BLENDER" ] && command -v blender >/dev/null 2>&1; then BLENDER="$(command -v blender)"; fi
if [ -z "$BLENDER" ]; then
  echo "Blender wasn't found in Applications. Install it from https://www.blender.org/download/"
  echo "or open Blender, go to the Scripting tab, open build_blend.py and click Run Script."
  read -r -p "Press Return to close."
  exit 1
fi
echo "Using $BLENDER"
"$BLENDER" --background --python-exit-code 1 --python build_blend.py
status=$?
if [ $status -eq 0 ] && ls ./*.blend >/dev/null 2>&1; then
  echo ""
  echo "Done. Opening the folder..."
  open .
else
  echo ""
  echo "Something went wrong (see above)."
  read -r -p "Press Return to close."
fi
