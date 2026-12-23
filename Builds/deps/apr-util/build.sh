#!/bin/sh
VERSION=1.6.6
URL=https://archive.apache.org/dist/apr/apr-util-$VERSION.tar.bz2
SHA256=aa77dd25f036731b7246abbfbebe6cc813b42799b62c874bc82bd4e1f90f2918

. "$(dirname "$0")/../../common.sh"

dep apr
dep_begin apr-util "$VERSION"
archive=$(fetch "$URL" "apr-util-$VERSION.tar.bz2" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-apr-util" --strip-components=1
cd "$WORK/src/dep-apr-util"
step apr-util-configure ./configure --prefix="$DEP" --with-apr="$DEPS/apr" --disable-util-dso
step apr-util-make make -j"$JOBS"
step apr-util-install make install
rm -f "$DEP"/lib/libaprutil-1.*dylib
sed -i '' -e "s/^dlname=.*/dlname=''/" -e "s/^library_names=.*/library_names=''/" \
  "$DEP/lib/libaprutil-1.la"
mkdir -p "$DEP/LICENSES"
cat LICENSE NOTICE >"$DEP/LICENSES/apr-util"
dep_done
echo "ok   dep apr-util $VERSION: static in $DEP"
