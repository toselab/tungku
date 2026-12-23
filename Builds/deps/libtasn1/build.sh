#!/bin/sh
VERSION=4.21.0
URL=https://ftp.gnu.org/gnu/libtasn1/libtasn1-$VERSION.tar.gz
SHA256=1d8a444a223cc5464240777346e125de51d8e6abf0b8bac742ac84609167dc87

. "$(dirname "$0")/../../common.sh"

dep_begin libtasn1 "$VERSION"
archive=$(fetch "$URL" "libtasn1-$VERSION.tar.gz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-libtasn1" --strip-components=1
cd "$WORK/src/dep-libtasn1"
step libtasn1-configure ./configure --prefix="$DEP" --disable-shared --enable-static --with-pic \
  --disable-doc --disable-valgrind-tests
step libtasn1-make make -j"$JOBS" -C lib
step libtasn1-install make -C lib install
mkdir -p "$DEP/LICENSES"
cp COPYING.LESSERv2 "$DEP/LICENSES/libtasn1"
dep_done
echo "ok   dep libtasn1 $VERSION: static library only in $DEP"
