#!/usr/bin/env bash
# Runs once after the container is created.
set -euo pipefail

TEMPLATE=/workspaces/microsite-template

# Volumes are created root-owned; hand them to the dev user.
sudo chown node:node "$TEMPLATE/web/node_modules" "$TEMPLATE/api/node_modules"

make -C "$TEMPLATE" install
