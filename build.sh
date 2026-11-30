#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
[[ "$(uname -sm)" == "Darwin arm64" ]] || { echo "An Apple silicon Mac is required." >&2; exit 1; }
export MACOSX_DEPLOYMENT_TARGET=14.0
build=.build
cache="$build/assets"
app="dist/Filter Only.app"
contents="$app/Contents"
resources="$contents/Resources"
mkdir -p "$cache" dist
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
rm -rf "$app"
mkdir -p "$contents/MacOS" "$contents/Helpers" "$resources"
xcrun swiftc -O -whole-module-optimization -swift-version 5 Sources/*.swift Sources/Reference/*.swift -o "$contents/MacOS/FilterOnly"
xcrun swiftc -O -parse-as-library Helpers/Replace.swift -o "$contents/Helpers/replace"
python3 Tools/fetch.py "$cache"
bash Tools/build-ffmpeg.sh "$cache/ffmpeg-9.1.tar.xz" "$cache/dav1d-1.5.4.tar.xz" "$contents/Helpers/ffmpeg"
for name in yolo26{n,s,m,l,x}-seg; do
  unzip -oq "$cache/$name.zip" -d "$stage/$name"
  xcrun coremlcompiler compile "$stage/$name/$name.mlpackage" "$resources"
done
for model in "$cache/"*.mlmodel; do xcrun coremlcompiler compile "$model" "$resources"; done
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
"$contents/Helpers/gh" attestation trusted-root > "$resources/trusted_root.jsonl"
test -s "$resources/trusted_root.jsonl"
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
