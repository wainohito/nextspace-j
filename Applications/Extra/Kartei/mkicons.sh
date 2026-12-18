#!/bin/bash
# Kartei's icons: a box of index cards, the front one with lines and a tab.
# ImageMagick; 48 px and 96 px representations in one TIFF (mkicon2).
set -e
cd "$(dirname "$0")"
W=/var/tmp/kticon
mkdir -p "$W"

convert -size 96x96 xc:none \
  -draw "fill #f4f0e0 stroke #444444 stroke-width 2 rectangle 22,10 86,52" \
  -draw "fill #f8f4e6 stroke #444444 stroke-width 2 rectangle 16,18 80,60" \
  -draw "fill #fffdf4 stroke #222222 stroke-width 2 path 'M 10,30 L 30,30 L 34,24 L 52,24 L 56,30 L 74,30 L 74,72 L 10,72 Z'" \
  -draw "stroke #c03030 stroke-width 1.5 line 14,40 70,40" \
  -draw "stroke #7090c0 stroke-width 1 line 14,49 70,49 line 14,57 70,57 line 14,65 70,65" \
  -draw "fill #2a2a2a stroke none rectangle 18,44 40,47 rectangle 18,52 56,55 rectangle 18,60 48,63" \
  -draw "fill #9a6a3a stroke #3a2410 stroke-width 2 path 'M 4,58 L 80,58 L 92,48 L 92,84 L 80,92 L 4,92 Z'" \
  -draw "fill #b88250 stroke #3a2410 stroke-width 2 rectangle 4,58 80,92" \
  -draw "fill #e8e0c8 stroke #3a2410 stroke-width 1.5 rectangle 32,68 52,78" \
  "$W/app96.png"
convert "$W/app96.png" -resize 48x48 "$W/app48.png"

convert -size 96x96 xc:none \
  -draw "fill white stroke #333333 stroke-width 2 path 'M 18,6 L 64,6 L 80,22 L 80,90 L 18,90 Z'" \
  -draw "fill #dddddd stroke #333333 stroke-width 2 path 'M 64,6 L 64,22 L 80,22 Z'" \
  -draw "fill #fffdf4 stroke #222222 stroke-width 1.5 path 'M 26,40 L 36,40 L 39,35 L 50,35 L 53,40 L 70,40 L 70,74 L 26,74 Z'" \
  -draw "stroke #c03030 stroke-width 1 line 29,48 67,48" \
  -draw "stroke #7090c0 stroke-width 1 line 29,56 67,56 line 29,64 67,64" \
  "$W/doc96.png"
convert "$W/doc96.png" -resize 48x48 "$W/doc48.png"

. /Developer/Makefiles/GNUstep.sh
/var/tmp/mkicon2 Kartei.tiff "$W/app48.png" "$W/app96.png"
/var/tmp/mkicon2 KarteiDoc.tiff "$W/doc48.png" "$W/doc96.png"
convert "$W/app96.png" "$W/doc96.png" +append /var/tmp/kticons.png
ls -la Kartei.tiff KarteiDoc.tiff
