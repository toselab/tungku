#!/bin/sh
VERSION=10
URL=https://www.ijg.org/files/jpegsrc.v$VERSION.tar.gz
SHA256=8b9eaa13242690ebd03e1728ab1edf97a81a78ed6e83624d493655f31ac95ab5

. "$(dirname "$0")/../../common.sh"

dep_begin jpeg "$VERSION"
archive=$(fetch "$URL" "jpegsrc.v$VERSION.tar.gz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-jpeg" --strip-components=1
cd "$WORK/src/dep-jpeg"
step jpeg-configure ./configure --prefix="$DEP" --disable-shared --enable-static --with-pic
step jpeg-make make -j"$JOBS"
step jpeg-install make install
mkdir -p "$DEP/LICENSES"
cp README "$DEP/LICENSES/jpeg"
dep_done
echo "ok   dep jpeg $VERSION: static in $DEP"
