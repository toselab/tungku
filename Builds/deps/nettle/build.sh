#!/bin/sh
VERSION=4.0
URL=https://ftp.gnu.org/gnu/nettle/nettle-$VERSION.tar.gz
SHA256=3addbc00da01846b232fb3bc453538ea5468da43033f21bb345cb1e9073f5094

. "$(dirname "$0")/../../common.sh"

dep gmp
dep_begin nettle "$VERSION"
archive=$(fetch "$URL" "nettle-$VERSION.tar.gz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-nettle" --strip-components=1
cd "$WORK/src/dep-nettle"
step nettle-configure ./configure --prefix="$DEP" --disable-shared --enable-static \
  --disable-documentation --disable-openssl \
  CPPFLAGS="-I$DEPS/gmp/include" LDFLAGS="-L$DEPS/gmp/lib"
step nettle-make make -j"$JOBS"
step nettle-check make check
step nettle-install make install
[ -f "$DEP/lib/libhogweed.a" ] || { echo "FAIL nettle: no libhogweed.a, GMP was not found"; exit 1; }
mkdir -p "$DEP/LICENSES"
{
  echo "Nettle is dual licenced under the GNU General Public License version 2 or later,"
  echo "and the GNU Lesser General Public License version 3 or later (its manual, \"Copyright\")."
  echo
  cat COPYINGv2
} >"$DEP/LICENSES/nettle"
dep_done
echo "ok   dep nettle $VERSION: static in $DEP"
