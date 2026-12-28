#!/usr/bin/env bash
cd "$(dirname "$0")/.."
ffmpeg=$(/usr/bin/which ffmpeg) || { echo "ERROR: ffmpeg is not installed" > /dev/stderr; exit 1; }
source ./script/setup.sh

folder=$(mktemp -d)
trap '/bin/rm -rf "$folder"' EXIT

# The arguments are those of `swift test`, e.g. --jobs 2. In a folder of its own: with README_PICTURES the app has the name of the release
README_PICTURES="$folder" xcode-swift test --scratch-path .build/readme-pictures -Xswiftc -DREADME_PICTURES --filter ReadmePictures "$@"

"$ffmpeg" -v error -y -i "$folder/film/pictures.ffconcat" -fps_mode vfr -loop 0 \
    -vf 'scale=960:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=200[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle' \
    "$folder/desktop.gif"
cp "$folder"/*.png "$folder"/*.gif docs/screenshots
