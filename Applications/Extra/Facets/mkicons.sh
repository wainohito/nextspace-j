#!/bin/bash
# Facets' icons: three worksheets one behind another (the pages of a
# dimension), the front one with its names and a tile.  ImageMagick; 96 px
# and 48 px representations in one TIFF (mkicon2).
set -e
cd "$(dirname "$0")"
W=/var/tmp/fcicon
mkdir -p "$W"

sheet() {  # x y: a sheet of 52x44 at x,y (in the 96 px design)
  echo "fill white stroke #333333 stroke-width 2 rectangle $1,$2 $(($1+52)),$(($2+44))"
}

# the app: sheets with grids
convert -size 96x96 xc:none \
  -draw "$(sheet 34 8)" \
  -draw "$(sheet 24 18)" \
  -draw "fill white stroke #222222 stroke-width 2 rectangle 10,30 72,84" \
  -draw "fill #b8c4d8 stroke none rectangle 11,31 71,41" \
  -draw "fill #b8c4d8 stroke none rectangle 11,31 27,83" \
  -draw "stroke #8a8a8a stroke-width 1 line 11,52 71,52 line 11,63 71,63 line 11,74 71,74 line 42,31 42,83 line 57,31 57,83" \
  -draw "stroke #222222 stroke-width 1 line 11,41 71,41 line 27,31 27,83" \
  -draw "fill #2050a0 stroke none rectangle 44,54 55,61 rectangle 59,65 70,72" \
  -draw "fill #c8c8c8 stroke #222222 stroke-width 1.5 rectangle 52,72 90,88" \
  -draw "stroke white stroke-width 1 line 53,73 89,73 line 53,73 53,87" \
  -draw "fill #222222 stroke none rectangle 58,78 84,82" \
  "$W/app96.png"
convert "$W/app96.png" -resize 48x48 "$W/app48.png"

# the document: a page with a folded corner and the sheets
convert -size 96x96 xc:none \
  -draw "fill white stroke #333333 stroke-width 2 path 'M 18,6 L 64,6 L 80,22 L 80,90 L 18,90 Z'" \
  -draw "fill #dddddd stroke #333333 stroke-width 2 path 'M 64,6 L 64,22 L 80,22 Z'" \
  -draw "fill white stroke #555555 stroke-width 1.5 rectangle 32,34 70,62" \
  -draw "fill white stroke #222222 stroke-width 1.5 rectangle 26,40 64,72" \
  -draw "fill #b8c4d8 stroke none rectangle 27,41 63,47 rectangle 27,41 36,71" \
  -draw "stroke #8a8a8a stroke-width 1 line 27,54 63,54 line 27,62 63,62 line 46,41 46,71" \
  "$W/doc96.png"
convert "$W/doc96.png" -resize 48x48 "$W/doc48.png"

. /Developer/Makefiles/GNUstep.sh
/var/tmp/mkicon2 Facets.tiff "$W/app48.png" "$W/app96.png"
/var/tmp/mkicon2 FacetsDoc.tiff "$W/doc48.png" "$W/doc96.png"
convert "$W/app96.png" "$W/doc96.png" +append /var/tmp/fcicons.png
ls -la Facets.tiff FacetsDoc.tiff
