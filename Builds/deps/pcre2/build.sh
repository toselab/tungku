#!/bin/sh
VERSION=10.49
URL=https://github.com/PCRE2Project/pcre2/releases/download/pcre2-$VERSION/pcre2-$VERSION.tar.bz2
SHA256=53c156e1ba416a20da8e65395daa132da0d80e76910424caca3fcdae7831d384

. "$(dirname "$0")/../../common.sh"

dep_begin pcre2 "$VERSION"
archive=$(fetch "$URL" "pcre2-$VERSION.tar.bz2" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-pcre2" --strip-components=1
cd "$WORK/src/dep-pcre2"
step pcre2-configure ./configure --prefix="$DEP" --disable-shared --enable-static --with-pic
step pcre2-make make -j"$JOBS"
step pcre2-install make install
mkdir -p "$DEP/LICENSES"
cp LICENCE.md "$DEP/LICENSES/pcre2"
dep_done
echo "ok   dep pcre2 $VERSION: static in $DEP"
