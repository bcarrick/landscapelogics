#!/usr/bin/env bash
# Installs the Maestro CLI on the CI runner.
set -euo pipefail

curl -fsSL "https://get.maestro.mobile.dev" | bash
echo "$HOME/.maestro/bin" >> "$GITHUB_PATH"
