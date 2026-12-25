#!/bin/bash
# Installs Cutroom on this Mac: checks for Apple's developer tools and Homebrew, builds the app and opens it.
# The app's setup wizard does the rest. Safe to run again, e.g. after `git pull`.
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

[ "$(uname)" = Darwin ] || { echo "Cutroom is a Mac app."; exit 1; }
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || { echo "Cutroom needs macOS 15 or later."; exit 1; }

if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install || true
  echo "Finish installing Apple's command line tools in the window that opened, then run ./install.sh again."
  exit 1
fi

if ! command -v brew >/dev/null; then
  echo "Cutroom uses Homebrew (https://brew.sh) to install its video tools."
  read -r -p "Install Homebrew now? It asks for your Mac password. [y/N] " yes
  case "$yes" in
    y|Y) /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" ;;
    *) echo "Install Homebrew, then run ./install.sh again."; exit 1 ;;
  esac
fi

bash 07_scripts/setup.sh folders
echo "Building Cutroom (about a minute the first time)…"
zsh Cutroom/bundle.sh
open Cutroom/Cutroom.app
echo "Cutroom is open. Its setup takes it from here."
