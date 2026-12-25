#!/usr/bin/env bash
# Upload a finished video to the Vercel Blob store and print its public URL (for Buffer).
# Usage: 07_scripts/upload.sh 05_exports/2026-12-01_lava-lamp_master.mp4
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:$HOME/Library/Application Support/Cutroom/bin"      # where the setup puts vercel
[ -f "${1:-}" ] || { echo "usage: $0 <video file>" >&2; exit 1; }

# The upload key (OIDC token) expires after ~12h, so refresh it every run.
vercel env pull .env.local --yes </dev/null >/dev/null 2>&1
set -a; source .env.local; set +a

vercel blob put "$1" --access public --add-random-suffix --pathname "videos/$(basename "$1")" </dev/null 2>&1 \
  | grep -oE 'https://[^ ]+\.public\.blob\.vercel-storage\.com/[^ ]+' | tail -1
