#!/bin/sh
VERSION=1.7.6
URL=https://archive.apache.org/dist/apr/apr-$VERSION.tar.bz2
SHA256=49030d92d2575da735791b496dc322f3ce5cff9494779ba8cc28c7f46c5deb32

. "$(dirname "$0")/../../common.sh"

dep_begin apr "$VERSION"
archive=$(fetch "$URL" "apr-$VERSION.tar.bz2" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-apr" --strip-components=1
cd "$WORK/src/dep-apr"
step apr-configure ./configure --prefix="$DEP"
step apr-make make -j"$JOBS"
step apr-install make install
rm -f "$DEP"/lib/libapr-1.*dylib
sed -i '' -e "s/^dlname=.*/dlname=''/" -e "s/^library_names=.*/library_names=''/" \
  "$DEP/lib/libapr-1.la"
mkdir -p "$DEP/LICENSES"
cat LICENSE NOTICE >"$DEP/LICENSES/apr"
dep_done
echo "ok   dep apr $VERSION: static in $DEP, libtool still builds shared modules"
