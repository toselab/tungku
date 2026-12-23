#!/bin/sh
VERSION=1.6.59
URL=https://download.sourceforge.net/libpng/libpng-$VERSION.tar.xz
SHA256=d80dd2a38a37f803cb9b6ac7b14bd6e74ddc3b654780a8380bdf93523fdb4389

. "$(dirname "$0")/../../common.sh"

dep_begin libpng "$VERSION"
archive=$(fetch "$URL" "libpng-$VERSION.tar.xz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-libpng" --strip-components=1
cd "$WORK/src/dep-libpng"
step libpng-configure ./configure --prefix="$DEP" --disable-shared --enable-static --with-pic
step libpng-make make -j"$JOBS"
step libpng-install make install
sed -i '' '/^Requires.private: zlib/d' "$DEP/lib/pkgconfig/libpng16.pc"
mkdir -p "$DEP/LICENSES"
cp LICENSE "$DEP/LICENSES/libpng"
dep_done
echo "ok   dep libpng $VERSION: static in $DEP"
