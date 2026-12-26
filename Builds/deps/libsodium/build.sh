#!/bin/sh
VERSION=1.0.23
URL=https://github.com/jedisct1/libsodium/releases/download/$VERSION-RELEASE/libsodium-$VERSION.tar.gz
SHA256=7a43b97568d3a6b6dbfe1ccef8f13a7a0a04d8ec06499c0353014d5bfe47adf4

. "$(dirname "$0")/../../common.sh"

dep_begin libsodium "$VERSION"
archive=$(fetch "$URL" "libsodium-$VERSION.tar.gz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-libsodium" --strip-components=1
cd "$WORK/src/dep-libsodium"
step libsodium-configure ./configure --prefix="$DEP" --disable-shared --enable-static --with-pic
step libsodium-make make -j"$JOBS"
step libsodium-install make install
mkdir -p "$DEP/LICENSES"
cp LICENSE "$DEP/LICENSES/libsodium"
dep_done
echo "ok   dep libsodium $VERSION: static in $DEP"
