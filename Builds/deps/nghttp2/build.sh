#!/bin/sh
VERSION=1.71.0
URL=https://github.com/nghttp2/nghttp2/releases/download/v$VERSION/nghttp2-$VERSION.tar.xz
SHA256=c0f55121d88650e4b9227aec28cebaf664d2417ca60fe70be0f8d38829f52116

. "$(dirname "$0")/../../common.sh"

dep_begin nghttp2 "$VERSION"
tools pkg-config
archive=$(fetch "$URL" "nghttp2-$VERSION.tar.xz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-nghttp2" --strip-components=1
cd "$WORK/src/dep-nghttp2"
step nghttp2-configure ./configure --prefix="$DEP" --enable-lib-only --disable-shared \
  --enable-static --with-pic
step nghttp2-make make -j"$JOBS"
step nghttp2-install make install
mkdir -p "$DEP/LICENSES"
cp COPYING "$DEP/LICENSES/nghttp2"
dep_done
echo "ok   dep nghttp2 $VERSION: static library only in $DEP"
