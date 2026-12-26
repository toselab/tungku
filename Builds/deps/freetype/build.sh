#!/bin/sh
VERSION=2.15.0
URL=https://download.savannah.gnu.org/releases/freetype/freetype-$VERSION.tar.xz
SHA256=93cd47eb719c325107f2d3cf087d06299e944c3b48a40b55537302304dea1dd5

. "$(dirname "$0")/../../common.sh"

dep libpng
dep_begin freetype "$VERSION"
tools pkg-config
archive=$(fetch "$URL" "freetype-$VERSION.tar.xz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-freetype" --strip-components=1
cd "$WORK/src/dep-freetype"
export PKG_CONFIG_LIBDIR="$DEPS/libpng/lib/pkgconfig"
step freetype-configure ./configure --prefix="$DEP" --disable-shared --enable-static --with-pic \
  --with-zlib=yes --with-bzip2=yes --with-png=yes --with-harfbuzz=no --with-brotli=no \
  ac_cv_header_hvf_Scaler_h=no \
  ZLIB_CFLAGS="-I$SDK/usr/include" ZLIB_LIBS=-lz BZIP2_CFLAGS="-I$SDK/usr/include" BZIP2_LIBS=-lbz2
step freetype-make make -j"$JOBS"
step freetype-install make install
mkdir -p "$DEP/LICENSES"
{
  echo "Portions of this software are copyright The FreeType Project (https://freetype.org). All rights reserved."
  echo
  cat docs/FTL.TXT
} >"$DEP/LICENSES/freetype"
dep_done
echo "ok   dep freetype $VERSION: static in $DEP (png, zlib, bzip2, no HarfBuzz, no hvf)"
