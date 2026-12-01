#!/usr/bin/env bash
set -euo pipefail

output_dir=${1:?Package output directory required}
requested=${INTEGRATIONS:-}
mkdir -p "$output_dir"
output_dir=$(cd "$output_dir" && pwd)
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT

build() {
    local repository=$1 name=$2
    git clone --quiet --depth 1 "https://github.com/$repository.git" "$build_dir/$name"
    make -C "$build_dir/$name" clean package DEBUG=0 FINALPACKAGE=1
    mv "$build_dir/$name"/packages/*.deb "$output_dir/$name.deb"
}

selected() {
    [[ ",$requested," == *",$1,"* ]]
}

requested=${requested//[[:space:]]/}
IFS=, read -r -a selections <<< "$requested"
for name in "${selections[@]}"; do
    case "$name" in
        YouPiP|YTUHD|YouQuality|ReturnYouTubeDislikes|YTABConfig|DontEatMyContent|'') ;;
        *) printf 'Unknown integration: %s\n' "$name" >&2; exit 1 ;;
    esac
done

if selected YouPiP || selected YTUHD || selected YouQuality || selected ReturnYouTubeDislikes || selected DontEatMyContent; then
    build PoomSmart/YouGroupSettings group-settings
fi
if selected YouPiP || selected YTUHD || selected YouQuality; then
    build PoomSmart/YTVideoOverlay video-overlay
fi
if selected YouPiP; then build PoomSmart/YouPiP youpip; fi
if selected YTUHD; then build Tonwalter888/YTUHD ytuhd; fi
if selected YouQuality; then build PoomSmart/YouQuality youquality; fi
if selected ReturnYouTubeDislikes; then build PoomSmart/Return-YouTube-Dislikes return-youtube-dislikes; fi
if selected YTABConfig; then build PoomSmart/YTABConfig ytabconfig; fi
if selected DontEatMyContent; then build therealFoxster/DontEatMyContent dont-eat-my-content; fi
