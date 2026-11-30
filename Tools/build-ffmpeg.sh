#!/bin/bash
set -euo pipefail
archive=$1
dav1d_archive=$2
output=$3
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
tar -xf "$archive" -C "$stage"
tar -xf "$dav1d_archive" -C "$stage"
# Link the AV1 decoder into the existing offline helper. ARM64 assembly and both
# 8-bit and high-bit-depth decoding remain enabled.
meson setup "$stage/dav1d-build" "$stage"/dav1d-*/ --prefix="$stage/install" --libdir=lib \
  --buildtype=release --default-library=static --wrap-mode=nodownload \
  -Denable_tools=false -Denable_tests=false -Denable_examples=false
meson compile -C "$stage/dav1d-build" -j "$(sysctl -n hw.ncpu)"
meson install -C "$stage/dav1d-build" --no-rebuild
export PKG_CONFIG_PATH="$stage/install/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
pushd "$stage"/ffmpeg-* >/dev/null
./configure --prefix="$stage/install" --disable-everything --disable-autodetect --disable-network \
  --disable-doc --disable-debug --disable-ffplay --disable-ffprobe --enable-ffmpeg \
  --enable-libdav1d --pkg-config-flags=--static --enable-zlib --enable-bzlib --enable-protocol=file \
  --enable-demuxer=matroska,avi,asf,flv,ogg,mpegps,mpegts,mxf,mov,image2 \
  --enable-muxer=mov,image2 --enable-encoder=prores_ks,pcm_s16le,png \
  --enable-decoder=libdav1d,h264,hevc,vp8,vp9,mpeg1video,mpeg2video,mpeg4,mjpeg,ffv1,huffyuv,prores,wmv1,wmv2,wmv3,vc1,theora,flv,aac,ac3,eac3,mp3,mp2,opus,vorbis,flac,alac,wmav1,wmav2,pcm_s16le,pcm_s24le,pcm_f32le,qoi,exr,hdr,pcx,dpx,pfm,pgm,ppm,pam \
  --enable-parser=av1,h264,hevc,vp8,vp9,mpegvideo,mpeg4video,mpegaudio,aac,ac3,opus,vorbis,flac \
  --enable-filter=scale,format,aresample,aformat,trim,atrim,transpose,hflip,vflip,crop,null,anull,buffer,buffersink,abuffer,abuffersink \
  > "$stage/configure.log" || { cat "$stage/configure.log"; exit 1; }
make -s -j"$(sysctl -n hw.ncpu)" ffmpeg > "$stage/make.log" || { tail -50 "$stage/make.log"; exit 1; }
strip ffmpeg
# A build Mac may also have a package-manager dav1d. An installed app must load
# its decoder without that library remaining on the machine.
otool -L ffmpeg > "$stage/linked-libraries"
if grep -Ei 'libdav1d[^/ ]*\.dylib' "$stage/linked-libraries"; then
  echo "AV1 decoder was dynamically linked." >&2
  exit 1
fi
popd >/dev/null
install -m 755 "$stage"/ffmpeg-*/ffmpeg "$output"
