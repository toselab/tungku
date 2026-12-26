#!/bin/sh
VERSION=1.6.0
URL=https://github.com/meta/zstd/releases/download/v$VERSION/zstd-$VERSION.tar.gz
SHA256=2ba599ae2a257976278e7e71e998433a387bfd18aa7b78678229fd5d84f5e9b8

. "$(dirname "$0")/../../common.sh"

dep_begin zstd "$VERSION"
archive=$(fetch "$URL" "zstd-$VERSION.tar.gz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-zstd" --strip-components=1
cd "$WORK/src/dep-zstd"
step zstd-make make -C lib -j"$JOBS" libzstd.a
step zstd-install make -C lib install-static install-includes install-pc PREFIX="$DEP"
mkdir -p "$DEP/LICENSES"
cp LICENSE "$DEP/LICENSES/zstd"
cp LICENSE "$DEP/LICENSES/libzstd"
dep_done
echo "ok   dep zstd $VERSION: static in $DEP"
