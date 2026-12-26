#!/bin/sh
VERSION=1.6.0
URL=https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-$VERSION.tar.gz
SHA256=e4ab7009bf0629fd11982d4c2aa83964cf244cffba7347ecd39019a9e38c4564

. "$(dirname "$0")/../../common.sh"

dep_begin libwebp "$VERSION"
archive=$(fetch "$URL" "libwebp-$VERSION.tar.gz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-libwebp" --strip-components=1
cd "$WORK/src/dep-libwebp"
step libwebp-configure ./configure --prefix="$DEP" --disable-shared --enable-static --with-pic \
  --enable-libwebpmux --enable-libwebpdemux --disable-png --disable-jpeg --disable-tiff \
  --disable-gif --disable-gl --disable-sdl --disable-wic
step libwebp-make make -j"$JOBS"
step libwebp-install make install
mkdir -p "$DEP/LICENSES"
cp COPYING "$DEP/LICENSES/libwebp"
cp PATENTS "$DEP/LICENSES/libwebp-patents"
dep_done
echo "ok   dep libwebp $VERSION: static in $DEP"
