#!/bin/sh
VERSION=2.1.13-stable
URL=https://github.com/libevent/libevent/releases/download/release-$VERSION/libevent-$VERSION.tar.gz
SHA256=f7e9383b8c0baa81b687e5b5eecc01beefaf1b19b64151d95ed61647fe7a315c

. "$(dirname "$0")/../../common.sh"

dep_begin libevent "$VERSION"
archive=$(fetch "$URL" "libevent-$VERSION.tar.gz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-libevent" --strip-components=1
cd "$WORK/src/dep-libevent"
step libevent-configure ./configure --prefix="$DEP" --disable-shared --enable-static --with-pic \
  --disable-openssl --disable-samples --disable-libevent-regress
step libevent-make make -j"$JOBS"
step libevent-install make install
mkdir -p "$DEP/LICENSES"
cp LICENSE "$DEP/LICENSES/libevent"
dep_done
echo "ok   dep libevent $VERSION: static in $DEP"
