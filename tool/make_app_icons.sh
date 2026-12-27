#!/usr/bin/env bash
# Draws every launcher icon from tool/app_icon.svg (needs Inkscape and
# ImageMagick). The Android 8+ icon is a vector and is not made here.
# Run from the repository root: bash tool/make_app_icons.sh
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
background='#100F0E'
inkscape tool/app_icon.svg -w 1024 -h 1024 -o "$work/mark.png" 2>/dev/null

# square: full bleed, no transparency. The mark is drawn 1.5/96 above the
# middle of its box, so it is moved down to sit in the centre.
magick -size 1024x1024 "xc:$background" \( "$work/mark.png" -resize 700x700 \) \
  -gravity center -geometry +0+11 -composite -alpha off "$work/square.png"
# rounded: transparent corners and a margin of $1 pixels of 1024.
rounded() {
  local end=$((1023 - $1)) side=$((1024 - 2 * $1))
  magick "$work/square.png" -resize "${side}x${side}" -background none \
    -gravity center -extent 1024x1024 \
    \( -size 1024x1024 xc:none -fill white \
       -draw "roundrectangle $1,$1 $end,$end $2,$2" \) \
    -compose DstIn -composite "$3"
}
rounded 24 210 "$work/rounded.png"
rounded 100 185 "$work/mac.png"

size() { magick "$1" -resize "$2x$2" -strip -depth 8 "$3"; }
for entry in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
  size "$work/rounded.png" "${entry#*:}" \
    "android/app/src/main/res/mipmap-${entry%%:*}/ic_launcher.png"
done
for file in ios/Runner/Assets.xcassets/AppIcon.appiconset/*.png; do
  size "$work/square.png" "$(identify -format %w "$file")" "$file"
done
for file in macos/Runner/Assets.xcassets/AppIcon.appiconset/*.png; do
  size "$work/mac.png" "$(identify -format %w "$file")" "$file"
done
magick "$work/rounded.png" -strip -define icon:auto-resize=256,128,64,48,32,24,16 \
  windows/runner/resources/app_icon.ico
size "$work/rounded.png" 256 linux/icons/com.brisk.porta.png
