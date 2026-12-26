#!/bin/sh
VERSION=1.12.0
URL=https://github.com/lz4/lz4/releases/download/v$VERSION/lz4-$VERSION.tar.gz
SHA256=90da509d3f0e5d4c6457ab1046a32c986a8e0785ab899086df1cffbcc2220954

. "$(dirname "$0")/../../common.sh"

dep_begin lz4 "$VERSION"
archive=$(fetch "$URL" "lz4-$VERSION.tar.gz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-lz4" --strip-components=1
cd "$WORK/src/dep-lz4"
step lz4-make make -C lib -j"$JOBS" liblz4.a
step lz4-install make -C lib install PREFIX="$DEP" BUILD_SHARED=no
mkdir -p "$DEP/LICENSES"
cp lib/LICENSE "$DEP/LICENSES/lz4"
dep_done
echo "ok   dep lz4 $VERSION: static in $DEP"
