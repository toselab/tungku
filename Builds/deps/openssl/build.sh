#!/bin/sh
VERSION=3.5.10
URL=https://github.com/openssl/openssl/releases/download/openssl-$VERSION/openssl-$VERSION.tar.gz
SHA256=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03

. "$(dirname "$0")/../../common.sh"

dep_begin openssl "$VERSION"
shared=$DEPS/openssl-shared
rm -rf "$shared"
archive=$(fetch "$URL" "openssl-$VERSION.tar.gz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-openssl" --strip-components=1
cd "$WORK/src/dep-openssl"
step openssl-configure ./Configure darwin64-arm64-cc --prefix="$DEP" --openssldir=/etc/ssl \
  no-tests no-docs
step openssl-make make -j"$JOBS"
step openssl-install make install_sw
mkdir -p "$shared/lib/pkgconfig" "$DEP/LICENSES"
cp -R "$DEP/include" "$shared/"
mv "$DEP"/lib/*.dylib "$shared/lib/"
for file in "$DEP"/lib/pkgconfig/*.pc; do
  sed "s|^prefix=.*|prefix=$shared|" "$file" >"$shared/lib/pkgconfig/$(basename "$file")"
done
rm -rf "$DEP/lib/engines-3" "$DEP/lib/ossl-modules"
cp LICENSE.txt "$DEP/LICENSES/openssl"
dep_done
echo "ok   dep openssl $VERSION: static in $DEP, dylibs in $shared"
