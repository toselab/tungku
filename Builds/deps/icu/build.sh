#!/bin/sh
VERSION=79.1
URL=https://github.com/unicode-org/icu/releases/download/release-$VERSION/icu4c-$VERSION-sources.tgz
SHA256=06fa63ecb521048f8082f12ad988f6b678d90cbd88aafce24cbc94902b191d99

. "$(dirname "$0")/../../common.sh"

dep_begin icu "$VERSION"
archive=$(fetch "$URL" "icu4c-$VERSION-sources.tgz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-icu" --strip-components=1
cd "$WORK/src/dep-icu/source"
step icu-configure ./configure --prefix="$DEP" --disable-shared --enable-static --disable-tests \
  --disable-samples --disable-extras --with-data-packaging=static
step icu-make make -j"$JOBS"
step icu-install make install
mkdir -p "$DEP/LICENSES"
cp ../LICENSE "$DEP/LICENSES/icu"
dep_done
echo "ok   dep icu $VERSION: static in $DEP"
