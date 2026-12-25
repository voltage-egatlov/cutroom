#!/usr/bin/env bash
# Print the series grade filter for an iPhone HLG clip.
# Usage: grade.sh <rgain> <bgain> [exposure_gain]
# Order: HDR->SDR tonemap -> white balance/exposure -> room_warm LUT @70% -> denoise -> light luma sharpen.
RG=${1:-1}; BG=${2:-1}; EX=${3:-1}
LUT="$(cd "$(dirname "$0")/.." && pwd)/06_assets/luts/room_warm.cube"
echo "zscale=tin=arib-std-b67:min=bt2020nc:pin=bt2020:rin=tv:t=linear:npl=203,format=gbrpf32le,zscale=p=bt709,tonemap=mobius:desat=0,zscale=t=bt709:m=bt709:r=tv,format=gbrp,colorchannelmixer=rr=$(echo "$RG*$EX"|bc -l):gg=$EX:bb=$(echo "$BG*$EX"|bc -l),split[_o][_l];[_l]lut3d=file='$LUT':interp=tetrahedral[_lt];[_lt][_o]blend=all_mode=normal:all_opacity=0.7,format=yuv420p,hqdn3d=1.5:1.5:6:6,unsharp=5:5:0.35:5:5:0"
