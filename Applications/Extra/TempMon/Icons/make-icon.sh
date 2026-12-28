#!/bin/sh
# TempMon.tiff (48 and 96 pixels) and nothing else; needs ImageMagick.
set -e
cd "$(dirname "$0")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
convert -size 512x512 xc:none \
  -fill '#1c1c20' -draw 'roundrectangle 186,24 326,360 70,70' -draw 'circle 256,376 256,490' \
  -fill '#f4f4f0' -draw 'roundrectangle 198,36 314,360 58,58' -draw 'circle 256,376 256,478' \
  -fill '#c8261c' -draw 'circle 256,376 256,454' -draw 'roundrectangle 232,150 280,380 24,24' \
  -fill '#ffffffa0' -draw 'ellipse 226,350 16,26 0,360' \
  -stroke '#1c1c20' -strokewidth 12 \
  -draw 'line 346,90 410,90' -draw 'line 346,150 386,150' -draw 'line 346,210 410,210' \
  -draw 'line 346,270 386,270' "$T/a.png"
convert "$T/a.png" \( +clone -background black -shadow 50x9+12+14 \) +swap \
  -background none -layers merge +repage -trim +repage \
  -gravity center -resize 500x500 -extent 512x512 "$T/b.png"
convert "$T/b.png" -resize 48x48 -units PixelsPerInch -density 72 -depth 8 -compress LZW "$T/1.tiff"
convert "$T/b.png" -resize 96x96 -units PixelsPerInch -density 144 -depth 8 -compress LZW "$T/2.tiff"
convert "$T/1.tiff" "$T/2.tiff" ../TempMon.tiff
