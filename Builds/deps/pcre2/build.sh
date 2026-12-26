#!/bin/sh
VERSION=10.50
URL=https://github.com/PCRE2Project/pcre2/releases/download/pcre2-$VERSION/pcre2-$VERSION.tar.bz2
SHA256=7fab184d17d8f24f52deb4eb3782af7484541913cbc75295c5d292b1cf9e1a1d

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
