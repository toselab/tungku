#!/bin/sh
VERSION=6.9.10
URL=https://github.com/kkos/oniguruma/releases/download/v$VERSION/onig-$VERSION.tar.gz
SHA256=2a5cfc5ae259e4e97f86b68dfffc152cdaffe94e2060b770cb827238d769fc05

. "$(dirname "$0")/../../common.sh"

dep_begin oniguruma "$VERSION"
archive=$(fetch "$URL" "onig-$VERSION.tar.gz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-oniguruma" --strip-components=1
cd "$WORK/src/dep-oniguruma"
step oniguruma-configure ./configure --prefix="$DEP" --disable-shared --enable-static --with-pic
step oniguruma-make make -j"$JOBS"
step oniguruma-install make install
mkdir -p "$DEP/LICENSES"
cp COPYING "$DEP/LICENSES/oniguruma"
dep_done
echo "ok   dep oniguruma $VERSION: static in $DEP"
