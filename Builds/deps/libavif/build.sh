#!/bin/sh
VERSION=1.4.2
URL=https://github.com/AOMediaCodec/libavif/archive/refs/tags/v$VERSION.tar.gz
SHA256=2b645287340ba5a631d268b551dc2d72bd73ac33335962dd36dcdb6d8366921d

. "$(dirname "$0")/../../common.sh"

dep libaom
dep_begin libavif "$VERSION"
tools cmake pkg-config
archive=$(fetch "$URL" "libavif-$VERSION.tar.gz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-libavif" --strip-components=1
cd "$WORK/src/dep-libavif"
export PKG_CONFIG_LIBDIR="$DEPS/libaom/lib/pkgconfig"
step libavif-configure cmake -S . -B out -DCMAKE_INSTALL_PREFIX="$DEP" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_PREFIX_PATH="$DEPS/libaom" \
  -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local;/opt/local" \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DBUILD_SHARED_LIBS=OFF -DAVIF_CODEC_AOM=SYSTEM \
  -DAVIF_LIBYUV=OFF -DAVIF_LIBSHARPYUV=OFF -DAVIF_LIBXML2=OFF -DAVIF_BUILD_APPS=OFF -DAVIF_BUILD_TESTS=OFF
step libavif-make cmake --build out -j"$JOBS"
step libavif-install cmake --install out
mkdir -p "$DEP/LICENSES"
cp LICENSE "$DEP/LICENSES/libavif"
dep_done
echo "ok   dep libavif $VERSION: static in $DEP (libaom)"
