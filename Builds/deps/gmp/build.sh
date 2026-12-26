#!/bin/sh
VERSION=6.3.0
URL=https://ftp.gnu.org/gnu/gmp/gmp-$VERSION.tar.xz
SHA256=a3c2b80201b89e68616f4ad30bc66aee4927c3ce50e33929ca819d5c43538898

. "$(dirname "$0")/../../common.sh"

dep_begin gmp "$VERSION"
archive=$(fetch "$URL" "gmp-$VERSION.tar.xz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-gmp" --strip-components=1
cd "$WORK/src/dep-gmp"
step gmp-configure ./configure --prefix="$DEP" --build="aarch64-apple-darwin$(uname -r | cut -d. -f1)" \
  --disable-shared --enable-static --with-pic
step gmp-make make -j"$JOBS"
step gmp-check make -j"$JOBS" check
step gmp-install make install
mkdir -p "$DEP/LICENSES"
{
  sed -n '1,/gnu.org.licenses/p' README
  echo
  cat COPYINGv2 COPYING.LESSERv3 COPYINGv3
} >"$DEP/LICENSES/gmp"
dep_done
echo "ok   dep gmp $VERSION: static in $DEP"
