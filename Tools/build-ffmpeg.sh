#!/bin/bash
set -euo pipefail
archive=$1
output=$2
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
tar -xf "$archive" -C "$stage"
pushd "$stage"/ffmpeg-* >/dev/null
./configure --prefix="$stage/install" --disable-everything --disable-autodetect --disable-network \
  --disable-doc --disable-debug --disable-ffplay --disable-ffprobe --enable-ffmpeg \
  --enable-zlib --enable-bzlib --enable-protocol=file \
  --enable-demuxer=matroska,avi,asf,flv,ogg,mpegps,mpegts,mxf,mov,image2 \
  --enable-muxer=mov,image2 --enable-encoder=prores_ks,pcm_s16le,png \
  --enable-decoder=h264,hevc,vp8,vp9,mpeg1video,mpeg2video,mpeg4,mjpeg,ffv1,huffyuv,prores,wmv1,wmv2,wmv3,vc1,theora,flv,aac,ac3,eac3,mp3,mp2,opus,vorbis,flac,alac,wmav1,wmav2,pcm_s16le,pcm_s24le,pcm_f32le,qoi,exr,hdr,pcx,dpx,pfm,pgm,ppm,pam \
  --enable-parser=h264,hevc,vp8,vp9,mpegvideo,mpeg4video,mpegaudio,aac,ac3,opus,vorbis,flac \
  --enable-filter=scale,format,aresample,aformat,trim,atrim,transpose,hflip,vflip,crop,null,anull,buffer,buffersink,abuffer,abuffersink \
  > "$stage/configure.log" || { cat "$stage/configure.log"; exit 1; }
make -s -j"$(sysctl -n hw.ncpu)" ffmpeg > "$stage/make.log" || { tail -50 "$stage/make.log"; exit 1; }
strip ffmpeg
popd >/dev/null
install -m 755 "$stage"/ffmpeg-*/ffmpeg "$output"
