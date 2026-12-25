#!/bin/bash
# Builds the programs that travel inside a downloadable Cutroom.app: ffmpeg, ffprobe, whisper-cli and Python.
# Homebrew's copies only run on the macOS they were built on, so these are made from source, for macOS 15 and later,
# with only what the pipeline uses. Apple silicon only. About 10 minutes the first time; each part is built once.
# Everything lands in Cutroom/.tools (git ignores it): src/ the sources, out/ what goes into the app.
# Nothing is installed on this Mac.
set -euo pipefail
cd "$(dirname "$0")"
[ "$(uname -m)" = arm64 ] || { echo "Build this on an Apple silicon Mac."; exit 1; }
T=$PWD/.tools; case "$T" in *" "*) echo "The path to this folder can't have spaces: ffmpeg's build breaks on them."; exit 1 ;; esac
SRC=$T/src; P=$T/prefix; OUT=$T/out; LOG=$T/log
mkdir -p "$SRC" "$P/lib/pkgconfig" "$P/include" "$OUT/bin" "$OUT/licenses" "$LOG"
export MACOSX_DEPLOYMENT_TARGET=15.0
# the prefix map keeps this Mac's folder names out of the programs
export CFLAGS="-O3 -arch arm64 -ffile-prefix-map=$T=." LDFLAGS="-arch arm64"; export CXXFLAGS=$CFLAGS
export PKG_CONFIG_LIBDIR=$P/lib/pkgconfig PKG_CONFIG_PATH=
J=$(sysctl -n hw.ncpu)

# name | address | sha256 (x264 has no releases: its commit is the check)
SOURCES="
freetype https://downloads.sourceforge.net/project/freetype/freetype2/2.15.0/freetype-2.15.0.tar.xz 93cd47eb719c325107f2d3cf087d06299e944c3b48a40b55537302304dea1dd5
fribidi https://github.com/fribidi/fribidi/releases/download/v1.0.18/fribidi-1.0.18.tar.xz 1de5e8073d035388b71d0b2d452b1da1f8caeea8a7702997b401fe1b6250727f
harfbuzz https://github.com/harfbuzz/harfbuzz/releases/download/15.2.0/harfbuzz-15.2.0.tar.xz e2ec49090744383cdbe7df808c1cedaafba06a97be8dc4211fe546ba585f12cb
libass https://github.com/libass/libass/releases/download/0.17.5/libass-0.17.5.tar.xz 2dca25c0e0c837ddf00b52011b3f82cac1e4ddd3ad018227806b0c2288864acc
zimg https://github.com/sekrit-twc/zimg/archive/refs/tags/release-3.0.6.tar.gz be89390f13a5c9b2388ce0f44a5e89364a20c1c57ce46d382b1fcc3967057577
x265 https://github.com/Multicorewareinc/x265/releases/download/4.4/x265_4.4.tar.gz b33b181351b004994cc02a92b4d24f389c2d666caf5edb8a96a43422e0989aee
ffmpeg https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz 1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
whisper https://github.com/ggml-org/whisper.cpp/archive/refs/tags/v1.9.6.tar.gz 7ab15dc88022d2425ad94dcffd8abbf1b6d7018089b4e48d6b40780738e0b445
python https://github.com/astral-sh/python-build-standalone/releases/download/20261215/cpython-3.13.18%2B20261215-aarch64-apple-darwin-install_only_stripped.tar.gz d48c41b0e03bb060c3a87e18b00e4b1947671fb0286fa6c9066e1637f40c82c8
"
X264_COMMIT=b35605ace3ddf7c1a5d67a2eb553f034aef41d55

fetch() {  # name url sha → unpacked in $SRC/name
  [ -e "$SRC/$1/.ok" ] && return
  curl -fsSL --retry 3 -o "$SRC/$1.tar" "$2"
  [ "$(shasum -a 256 "$SRC/$1.tar" | cut -d' ' -f1)" = "$3" ] || { echo "$1: the download doesn't match its checksum"; return 1; }
  mkdir -p "$SRC/$1"; tar -xf "$SRC/$1.tar" -C "$SRC/$1" --strip-components 1; touch "$SRC/$1/.ok"
}
fetch_x264() {
  [ -e "$SRC/x264/.ok" ] && return
  git init -q "$SRC/x264"; git -C "$SRC/x264" fetch -q --depth 1 https://code.videolan.org/videolan/x264.git $X264_COMMIT
  git -C "$SRC/x264" checkout -q FETCH_HEAD; touch "$SRC/x264/.ok"
}
part() {  # runs build_<name> once, output to a log
  [ -e "$P/.$1" ] && return
  set +e; ( set -e; cd "$SRC/$1"; "build_$1" ) > "$LOG/$1.log" 2>&1; local rc=$?; set -e     # inside an if, set -e does nothing
  if [ $rc = 0 ]; then touch "$P/.$1"; echo "  $1"
  else echo "$1 failed; the end of $LOG/$1.log:"; tail -15 "$LOG/$1.log"; return 1; fi
}
all() { local pids="" ok=0 x; for x in "$@"; do $x & pids="$pids $!"; done; for x in $pids; do wait "$x" || ok=1; done; return $ok; }

C="--prefix=$P --disable-shared --enable-static"
build_freetype() { export ac_cv_header_hvf_Scaler_h=no;  # Apple's HVF is only on the newest macOS
  ./configure $C --with-zlib=no --with-bzip2=no --with-png=no --with-harfbuzz=no --with-brotli=no; make -j4; make install; }
build_fribidi()  { ./configure $C --disable-dependency-tracking; make -j4 -C lib; make -C lib install; make install-pkgconfigDATA; }
build_harfbuzz() {  # one file holds the whole library
  clang++ $CXXFLAGS -std=c++17 -DHAVE_FREETYPE=1 -DHAVE_CORETEXT=1 -I"$P/include/freetype2" -c src/harfbuzz.cc -o hb.o
  ar rcs "$P/lib/libharfbuzz.a" hb.o; mkdir -p "$P/include/harfbuzz"; cp src/*.h "$P/include/harfbuzz/"
  cat > "$P/lib/pkgconfig/harfbuzz.pc" <<EOF
Name: harfbuzz
Description: text shaping
Version: 15.2.0
Libs: -L$P/lib -lharfbuzz -lfreetype -lc++ -framework CoreText -framework CoreGraphics -framework CoreFoundation
Cflags: -I$P/include/harfbuzz
EOF
}
build_libass() { ./configure $C --disable-dependency-tracking --disable-fontconfig --enable-coretext --disable-libunibreak; make -j4; make install; }
build_zimg() {   # its release has no configure script, so the sources are listed here
  local o=obj f; mkdir -p $o
  for f in $(find src/zimg -name '*.cpp' ! -path '*/x86/*' ! -path '*/p2p/*'); do echo "$f"; done > files
  xargs -P 6 -I{} sh -c 'clang++ $CXXFLAGS -std=c++17 -ffp-contract=off -DZIMG_ARM -Isrc/zimg -c "$1" -o obj/$(echo "$1" | tr / _).o' _ {} < files
  ar rcs "$P/lib/libzimg.a" $o/*.o; cp src/zimg/api/zimg.h src/zimg/api/zimg++.hpp "$P/include/"
  cat > "$P/lib/pkgconfig/zimg.pc" <<EOF
Name: zimg
Description: colour conversion
Version: 3.0.6
Libs: -L$P/lib -lzimg -lc++
Cflags: -I$P/include
EOF
}
build_x264() { ./configure --prefix="$P" --enable-static --enable-pic --disable-cli --extra-cflags="$CFLAGS" --extra-ldflags="$LDFLAGS"; make -j4; make install; }
build_x265() {   # 10-bit: the pipeline only uses it for HDR
  cmake -S source -B b -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$P" -DCMAKE_OSX_ARCHITECTURES=arm64 -DENABLE_SHARED=OFF -DENABLE_CLI=OFF \
    -DHIGH_BIT_DEPTH=ON -DCMAKE_POLICY_VERSION_MINIMUM=3.5
  cmake --build b -j6; cmake --install b
}
build_whisper() {
  cmake -S . -B b -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF \
    -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_OPENMP=OFF -DGGML_NATIVE=OFF -DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16
  cmake --build b -j6 --target whisper-cli
  cp b/bin/whisper-cli "$OUT/bin/"; strip "$OUT/bin/whisper-cli"
}
build_ffmpeg() {
  ./configure --prefix="$P" --cc=clang --arch=arm64 --enable-gpl --enable-static --disable-shared --disable-doc --disable-ffplay --disable-autodetect \
    --disable-debug --enable-libx264 --enable-libx265 --enable-libass --enable-libfreetype --enable-libharfbuzz --enable-libzimg \
    --enable-videotoolbox --enable-audiotoolbox --enable-zlib --enable-securetransport --pkg-config-flags=--static \
    --extra-cflags="-I$P/include" --extra-ldflags="-L$P/lib" --extra-libs=-lc++
  sed -i '' "s|$T|.|g" config.h        # ffmpeg shows its build settings, folder names and all
  make -j"$J"; cp ffmpeg ffprobe "$OUT/bin/"; strip "$OUT/bin/ffmpeg" "$OUT/bin/ffprobe"
}
build_python() {
  mkdir -p "$OUT/python"; cp -R bin lib "$OUT/python/"
  # parts the pipeline never touches
  cd "$OUT/python/lib"; local d=python3.13
  rm -rf $d/test $d/idlelib $d/tkinter $d/turtledemo $d/ensurepip $d/site-packages/pip* $d/lib-dynload/_tkinter* tcl* tk* itcl* thread* libtcl* libtk* pkgconfig
  "$OUT/python/bin/python3" -B -c 'import json, wave, difflib, fcntl, tempfile, colorsys, concurrent.futures'
}

if [ ! -x "$T/venv/bin/cmake" ]; then     # cmake and pkg-config, only for this
  python3 -m venv "$T/venv"; "$T/venv/bin/pip" -q install --only-binary :all: cmake==4.5.1 pkgconf==3.0.7.post0
  ln -sf pkgconf "$T/venv/bin/pkg-config"
fi
export PATH=$T/venv/bin:/usr/bin:/bin:/usr/sbin:/sbin

echo "Downloading…"
pids=""; while read -r n u s; do [ -z "$n" ] || { fetch "$n" "$u" "$s" & pids="$pids $!"; }; done <<< "$SOURCES"
fetch_x264 & pids="$pids $!"; for x in $pids; do wait "$x"; done
echo "Building…"
all "part freetype" "part fribidi" "part zimg" "part x264" "part python"
all "part harfbuzz" "part x265" "part whisper"
part libass
part ffmpeg

for x in freetype fribidi harfbuzz libass zimg x265 x264 ffmpeg whisper; do
  for f in COPYING.GPLv2 LICENSE.TXT docs/FTL.TXT COPYING LICENSE; do [ -f "$SRC/$x/$f" ] && { cp "$SRC/$x/$f" "$OUT/licenses/$x.txt"; break; }; done
done
cp "$OUT/python/lib/python3.13/LICENSE.txt" "$OUT/licenses/python.txt" 2>/dev/null || true
echo "$SOURCES
x264 https://code.videolan.org/videolan/x264.git $X264_COMMIT" > "$OUT/licenses/sources.txt"
# nothing may lean on this Mac's own libraries
for b in "$OUT"/bin/*; do
  otool -L "$b" | tail -n +2 | grep -vE '^\s+(/usr/lib|/System)/' && { echo "$b needs something outside macOS"; exit 1; }
done
if grep -rlF --exclude-dir=__pycache__ "$HOME" "$OUT"; then echo "These still name a folder on this Mac."; exit 1; fi
du -sh "$OUT"
