#!/bin/bash
# Gets this Mac and this folder ready to make videos. Cutroom's setup wizard runs it; it also works by hand.
#   setup.sh check          one line per tool: "<id> ok" or "<id> missing"
#   setup.sh install        installs what's missing, prints "PROGRESS <k>/<n> <what>"
#   setup.sh folders        makes the project's folders (never overwrites a file)
#   setup.sh music          a few free tracks (CC0) into 06_assets/music
#   setup.sh claude         installs Claude Code
#   setup.sh sample <clip>  a copy of the clip's first minute for the wizard's test cut
#   setup.sh sheet <video> <jpg>  six frames of a video side by side
#   setup.sh storage-check  "ready", or what's missing: cli, login, store
#   setup.sh storage        upload space for posting: the user's own Vercel Blob store
set -euo pipefail
cd "$(dirname "$0")/.."
OWN="$HOME/Library/Application Support/Cutroom/bin"      # tools the setup downloads itself
export PATH="$HOME/.local/bin:$PATH:$OWN:/opt/homebrew/bin:/usr/local/bin"
# A downloaded Cutroom.app brings its own video and speech tools (see _kit in common.py)
KIT="${CUTROOM_TOOLS:-$(cat 07_scripts/.tools 2>/dev/null || true)}"; [ -x "$KIT/ffmpeg" ] || KIT=""
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ENV_HINTS=1

MODEL=06_assets/models/ggml-small.en.bin
MODEL_URL=https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en.bin
MODEL_SHA=c6138d6d58ecc8322097e0f987c32f1be8bb0a18532a3f88f734d1bbf9c41e5d
MODEL_SIZE=487614201
MUSIC_URL=https://opengameart.org/sites/default/files/chill_beats.zip
PIPE=07_scripts/pipeline
TOOLS="brew video speech model eyes"
VERCEL_URL=https://registry.npmjs.org/@vercel/vc-native-darwin-arm64/-/vc-native-darwin-arm64-69.10.0.tgz
VERCEL_SHA=cedbc2b8a3fb591546be5e4a7ea42f5518620245afdb6dc95c8be6822393d5e1

ff() {  # ffmpeg or ffprobe
  local d; for d in "$KIT" /opt/homebrew/opt/ffmpeg-full/bin /usr/local/opt/ffmpeg-full/bin; do
    [ -x "$d/$1" ] && { echo "$d/$1"; return; }
  done
  echo "The video tools aren't installed." >&2; return 1
}

has() {
  case "$1$KIT" in brew?*|video?*|speech?*) return 0 ;; esac
  case $1 in
    brew)   command -v brew >/dev/null ;;
    video)  [ -x /opt/homebrew/opt/ffmpeg-full/bin/ffmpeg ] || [ -x /usr/local/opt/ffmpeg-full/bin/ffmpeg ] ;;
    speech) command -v whisper-cli >/dev/null ;;
    model)  [ "$(stat -f %z $MODEL 2>/dev/null)" = $MODEL_SIZE ] ;;
    eyes)   [ -x $PIPE/gaze ] && [ -x $PIPE/subject ] ;;
  esac
}

folders() {
  mkdir -p 00_ideas 01_raw 02_work 04_review 05_exports 06_assets/{fonts,models,music,sfx} 08_published style
  [ -e 00_ideas/item-backlog.md ] || cp templates/project/item-backlog.md 00_ideas/
  [ -e 08_published/log.csv ] || cp templates/project/log.csv 08_published/
}

get() {
  case $1 in
    brew)   echo "Homebrew has to be installed in Terminal: run ./install.sh in this folder." >&2; return 1 ;;
    video)  brew install ffmpeg-full ;;
    speech) brew install whisper.cpp ;;
    model)
      mkdir -p 06_assets/models
      curl -fL --retry 3 -C - -sS -o $MODEL.part $MODEL_URL &
      local pid=$!
      while kill -0 $pid 2>/dev/null; do
        sleep 1
        awk -v s="$(stat -f %z $MODEL.part 2>/dev/null || echo 0)" -v t=$MODEL_SIZE -v k=${k:-1} -v n=${n:-1} -v w="$(label model)" \
          'BEGIN { printf "PROGRESS %.3f/%d %s, %d%%\n", k - 1 + s / t, n, w, 100 * s / t }'
      done
      wait $pid
      if [ "$(shasum -a 256 $MODEL.part | cut -d' ' -f1)" != $MODEL_SHA ]; then
        rm -f $MODEL.part; echo "The speech model didn't download correctly. Try again." >&2; return 1
      fi
      mv $MODEL.part $MODEL ;;
    eyes)
      for t in gaze subject; do swiftc -O $PIPE/$t.swift -o $PIPE/$t; done ;;
  esac
}

label() {
  case $1 in
    brew) echo "Homebrew" ;; video) echo "Video tools" ;; speech) echo "Speech to text" ;;
    model) echo "Speech model (488 MB)" ;; eyes) echo "Face and object finder" ;;
  esac
}

get_vercel() {
  if [ "$(uname -m)" != arm64 ]; then brew install --cask vercel; return; fi
  local tmp; tmp=$(mktemp -d)
  curl -fL --retry 3 -sS -o "$tmp/v.tgz" $VERCEL_URL
  [ "$(shasum -a 256 "$tmp/v.tgz" | cut -d' ' -f1)" = $VERCEL_SHA ] || { echo "Vercel's tool didn't download correctly. Try again." >&2; return 1; }
  tar -xzf "$tmp/v.tgz" -C "$tmp" package/bin/vercel
  mkdir -p "$OWN"; mv "$tmp/package/bin/vercel" "$OWN/vercel"
}

storage_state() {
  if ! command -v vercel >/dev/null; then echo cli
  elif [ -f .vercel/project.json ] && grep -qs '^BLOB_' .env.local; then echo ready
  elif ! vercel whoami </dev/null >/dev/null 2>&1; then echo login
  else echo store; fi
}

case "${1:-}" in
  check)
    for t in $TOOLS; do if has $t; then echo "$t ok"; else echo "$t missing"; fi; done ;;
  install)
    folders
    todo=""; for t in $TOOLS; do has $t || todo="$todo $t"; done
    n=$(echo $todo | wc -w | tr -d ' '); k=0
    for t in $todo; do
      echo "PROGRESS $k/$n $(label $t)"; k=$((k + 1))
      get $t
      has $t || { echo "$(label $t) still isn't there after installing it." >&2; exit 1; }
    done
    echo "PROGRESS 1/1 done" ;;
  folders) folders ;;
  music)
    folders
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    curl -fL --retry 3 -sS -o "$tmp/m.zip" $MUSIC_URL
    unzip -qoj "$tmp/m.zip" '*.mp3' -x '__MACOSX/*' '*/._*' -d "$tmp/m"
    for f in "$tmp"/m/*.mp3; do
      name=$(basename "$f"); [ -e "06_assets/music/$name" ] || cp "$f" 06_assets/music/
    done ;;
  claude)
    command -v claude >/dev/null || curl -fsSL https://claude.ai/install.sh | bash ;;
  sample)
    [ -f "${2:-}" ] || { echo "No such clip: ${2:-}" >&2; exit 1; }
    FF=$(ff ffmpeg)
    # its own folders, so the test never mixes with real videos
    rm -rf style/sample/_sample 02_work/_sample; mkdir -p style/sample/_sample
    "$FF" -v error -y -i "$2" -t 60 -map 0:v:0 -map '0:a:0?' -c copy style/sample/_sample/clip.mov </dev/null ;;
  sheet)
    FF=$(ff ffmpeg); d=$("$(ff ffprobe)" -v error -show_entries format=duration -of csv=p=0 "$2" </dev/null)
    "$FF" -v error -y -i "$2" -vf "fps=6/$d,scale=360:-2,tile=6x1" -frames:v 1 "$3" </dev/null ;;
  storage-check) storage_state ;;
  storage)
    if [ "$(storage_state)" = cli ]; then echo "PROGRESS 0/4 Installing Vercel's tool"; get_vercel; fi
    if [ "$(storage_state)" = login ]; then echo "PROGRESS 1/4 Sign in to Vercel in your browser"; vercel login </dev/null; fi
    if [ "$(storage_state)" = store ]; then
      if [ ! -f .vercel/project.json ]; then
        echo "PROGRESS 2/4 Making a project"
        vercel project add cutroom </dev/null || true          # already there from an earlier try: use it
        vercel link --yes --project cutroom </dev/null
      fi
      vercel env pull .env.local --yes </dev/null >/dev/null
      if ! grep -qs '^BLOB_' .env.local; then
        echo "PROGRESS 3/4 Making the upload space"
        vercel blob create-store cutroom-videos --access public --yes </dev/null
        vercel env pull .env.local --yes </dev/null >/dev/null
      fi
    fi
    s=$(storage_state); [ "$s" = ready ] || { echo "The upload space isn't ready yet ($s)." >&2; exit 1; }
    echo "PROGRESS 4/4 done" ;;
  *) sed -n '2,13p' "$0" >&2; exit 2 ;;
esac
