#!/bin/sh
VERSION=1.0.22
URL=https://github.com/jedisct1/libsodium/releases/download/$VERSION-RELEASE/libsodium-$VERSION.tar.gz
SHA256=adbdd8f16149e81ac6078a03aca6fc03b592b89ef7b5ed83841c086191be3349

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
