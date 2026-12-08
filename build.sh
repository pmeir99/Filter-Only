#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
[[ "$(uname -sm)" == "Darwin arm64" ]] || { echo "An Apple silicon Mac is required." >&2; exit 1; }
# Build Liquid Glass for macOS 27 on Apple silicon.
sdk_supports_glass() {
  local sdk
  sdk=$(xcrun --sdk macosx --show-sdk-version 2>/dev/null) || return 1
  [[ ${sdk%%.*} =~ ^[0-9]+$ ]] && (( ${sdk%%.*} >= 27 ))
}
if ! sdk_supports_glass; then
  for xcode in /Applications/Xcode*.app; do
    [[ -d "$xcode/Contents/Developer" ]] || continue
    export DEVELOPER_DIR="$xcode/Contents/Developer"
    sdk_supports_glass && break
  done
fi
sdk_supports_glass || { echo "Building Filter Only requires the macOS 27 SDK or newer." >&2; exit 1; }
export MACOSX_DEPLOYMENT_TARGET=27.0
build=.build
cache="${FILTER_ASSET_CACHE:-$build/assets}"
app="dist/Filter Only.app"
contents="$app/Contents"
resources="$contents/Resources"
mkdir -p "$cache" dist
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
rm -rf "$app"
mkdir -p "$contents/MacOS" "$contents/Helpers" "$resources"
python3 Tools/fetch.py "$cache"
tar -xzf "$cache/Image-ExifTool-13.36.tar.gz" -C "$stage"
mkdir -p "$resources/ExifTool"
cp -R "$stage/Image-ExifTool-13.36/lib" "$stage/Image-ExifTool-13.36/exiftool" "$resources/ExifTool/"
python3 Tools/router.py "$cache" "$stage" "$resources"
xcrun coremlcompiler compile "$stage/RouterImage.mlpackage" "$resources"
python3 Tools/router.py "$cache" "$stage" "$resources" classifier
xcrun coremlcompiler compile "$stage/ClassifierImage.mlpackage" "$resources"
python3 Tools/anime_model.py "$cache/animeface.xml" "$stage/AnimeWeights.h"
xcrun clang -target arm64-apple-macos27.0 -O2 -I"$stage" -c Instrumentation/Anime.c -o "$stage/Anime.o"
xcrun clang -target arm64-apple-macos27.0 -O2 -c Instrumentation/Counters.c -o "$stage/Counters.o"
xcrun swiftc -target arm64-apple-macos27.0 -O -whole-module-optimization -swift-version 6 -strict-concurrency=complete -import-objc-header Instrumentation/Counters.h "$stage/Counters.o" "$stage/Anime.o" Sources/*.swift Sources/Reference/*.swift -o "$contents/MacOS/FilterOnly"
xcrun swiftc -target arm64-apple-macos27.0 -O -parse-as-library Helpers/Replace.swift -o "$contents/Helpers/replace"
codec="$build/codec/ffmpeg"
if [[ ! -x "$codec" ]]; then
  mkdir -p "$build/codec"
  bash Tools/build-ffmpeg.sh "$cache/ffmpeg-9.1.tar.xz" "$cache/dav1d-1.5.4.tar.xz" "$stage/ffmpeg"
  mv "$stage/ffmpeg" "$codec"
fi
install -m 755 "$codec" "$contents/Helpers/ffmpeg"
for name in yolo26{n,s,m,l,x}-seg; do
  unzip -oq "$cache/$name.zip" -d "$stage/$name"
  xcrun coremlcompiler compile "$stage/$name/$name.mlpackage" "$resources"
done
python3 Tools/convert_yunet.py "$cache/yunet.onnx" "$stage/YuNet.mlmodel"
for model in "$cache/"DeepLabV3FP16.mlmodel "$cache/"YOLOv3Int8LUT.mlmodel "$stage/YuNet.mlmodel"; do xcrun coremlcompiler compile "$model" "$resources"; done
python3 Tools/convert_attributes.py "$cache/fastface-large128.onnx" "$stage/FaceAttributes.mlpackage"
python3 Tests/check_attributes.py "$cache/fastface-large128.onnx" "$stage/FaceAttributes.mlpackage" "$cache"
xcrun coremlcompiler compile "$stage/FaceAttributes.mlpackage" "$resources"
python3 Tools/convert_skin.py "$cache/selfie.tflite" "$stage/SelfieSkin.mlpackage"
python3 Tests/check_skin.py "$stage/SelfieSkin.mlpackage" "$cache"
xcrun coremlcompiler compile "$stage/SelfieSkin.mlpackage" "$resources"
python3 Tools/convert_adult.py "$cache/adult-mobilenet.zip" "$stage/AdultContent.mlpackage"
python3 Tools/convert_adult.py "$cache/adult-mobilenet.zip" "$stage/AdultHalf.mlpackage" --half
python3 Tests/check_adult.py "$stage/AdultContent.mlpackage" "$cache" "$stage/AdultHalf.mlpackage" dist/diagnostics/classifier-precision.json
xcrun coremlcompiler compile "$stage/AdultContent.mlpackage" "$resources"
python3 Tools/samples.py "$cache" "$resources/Samples"
for helper in resvg gh; do
  unzip -oq "$cache/$helper.zip" -d "$stage/$helper"
  path=$(find "$stage/$helper" -type f -name "$helper" | head -1)
  install -m 755 "$path" "$contents/Helpers/$helper"
done
xcrun swift Tools/release_key.swift "$resources/ReleaseKey.pub"
xcrun swift Tools/icon.swift "$stage/icon.png"
mkdir -p "$stage/FilterOnly.iconset"
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    suffix=""; if [[ $scale == 2 ]]; then suffix="@2x"; fi
    sips -z "$((size*scale))" "$((size*scale))" "$stage/icon.png" --out "$stage/FilterOnly.iconset/icon_${size}x${size}${suffix}.png" >/dev/null
  done
done
iconutil -c icns "$stage/FilterOnly.iconset" -o "$resources/FilterOnly.icns"
cp -R Licenses "$resources/"
cp Configuration/filter.json "$resources/"
cp Resources/Info.plist "$contents/"
number=${BUILD_NUMBER:-0}
[[ "$number" =~ ^[0-9]+$ ]]
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $number" "$contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 1.0.$number" "$contents/Info.plist"
for helper in "$contents/Helpers/"*; do codesign --force --sign - "$helper"; done
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
ditto -c -k --keepParent "$app" dist/Filter-Only.zip
