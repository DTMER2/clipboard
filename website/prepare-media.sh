#!/bin/bash
set -euo pipefail

# Pass a current build that uses icon.icon, rather than the legacy AppIcon asset set.
app_bundle=${1:?Usage: bash website/prepare-media.sh /path/to/MacClipboard.app}
repo_root=$(cd "$(dirname "$0")/.." && pwd)
assets="$repo_root/website/assets"
mkdir -p "$assets"
sips -s format png "$app_bundle/Contents/Resources/icon.icns" --out "$assets/icon.png" >/dev/null

for name in panel shelf airdrop; do
  source_name="$name"
  if [[ "$name" != panel ]]; then source_name="$name-edited"; fi
  ffmpeg -hide_banner -loglevel error -y \
    -i "$repo_root/XcodeSupport/App/TutorialVideos/$source_name.m4v" \
    -map 0:v:0 -an -vf scale=1920:-2 -c:v libx264 -preset fast -crf 23 \
    -pix_fmt yuv420p -movflags +faststart "$assets/$name.mp4"
  case "$name" in
    panel) poster_time=1.5 ;;
    shelf) poster_time=3 ;;
    airdrop) poster_time=2.5 ;;
  esac
  ffmpeg -hide_banner -loglevel error -y -ss "$poster_time" \
    -i "$assets/$name.mp4" -frames:v 1 -q:v 3 "$assets/$name.jpg"
done
